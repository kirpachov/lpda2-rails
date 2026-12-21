# frozen_string_literal: true

module CleanupDatabase
  # Will merge duplicated images: for each group of duplicates the oldest one is kept, every reference to the others is
  # moved to it, then the others are marked as "deleted". Records and files are not removed.
  #
  # - Duplicated: same file and filename, see ImageFingerprint.
  #   With match_filename: false, the filename is ignored.
  # - References: dishes, categories, tags, ... (ImageToRecord), email pixels (Log::ImagePixel) and variants (blur).
  # - Images with a key (e.g. the ones used in emails) are never touched, nor used in place of others:
  #   changing the picture of a dish must not change the logo in the emails.
  # - Images whose file is missing and images already marked as deleted are skipped.
  #
  # Each group is saved on its own: when interrupted, what has been done is kept and it can be run again.
  #
  # Usage from rails console:
  #   CleanupDatabase::DeleteDuplicatedImages.run!(dry_run: true) # put dry_run: false to actually make changes
  class DeleteDuplicatedImages < ActiveInteraction::Base
    # Newer images are left alone: someone may have just uploaded them and be about to add them to a dish.
    time :older_than, default: -> { 1.day.ago }

    boolean :match_filename, default: true

    boolean :dry_run, default: true

    # @return [Hash] { id of the kept image => ids of the (to be) deleted images }
    def execute
      groups = duplicated_groups

      if dry_run
        print_dry_run(groups)
      else
        groups = groups.filter_map { |group| merge(group) }
        Rails.logger.info "#{self.class.name}: marked as deleted #{groups.sum { |group| group.size - 1 }} images"
      end

      groups.to_h { |keeper, *duplicates| [keeper.image_id, duplicates.map(&:image_id)] }
    end

    private

    Candidate = Struct.new(:image_id, :blob_id, :filename, :status, :byte_size, keyword_init: true)
    private_constant :Candidate

    # @return [Array<Array<Candidate>>] groups of at least two duplicates, the one to keep is the first.
    def duplicated_groups
      @duplicated_groups ||=
        candidates
        .group_by(&:byte_size).values.select(&:many?)
        # Files with different sizes can't be equal: only the remaining ones are read.
        .flat_map { |group| group.group_by { |candidate| fingerprint(candidate) }.except(nil).values }
        .select(&:many?)
    end

    def candidates
      attachments
        .where(record_id: Image.visible.original.where(key: nil).where("images.created_at < ?", older_than).select(:id))
        .joins(:blob).joins("INNER JOIN images ON images.id = active_storage_attachments.record_id")
        .order(:record_id)
        .pluck(:record_id, :blob_id, "images.filename", "images.status", "active_storage_blobs.byte_size")
        .map { |values| Candidate.new(**Candidate.members.zip(values).to_h) }
    end

    def attachments
      ActiveStorage::Attachment.where(record_type: "Image", name: "attached_image")
    end

    def fingerprint(candidate)
      ImageFingerprint.run!(image: Image.find(candidate.image_id), match_filename:).tap do |value|
        unreadable_ids << candidate.image_id if value.nil?
      end
    end

    def unreadable_ids
      @unreadable_ids ||= []
    end

    # @return [Array<Candidate>, nil] what has been merged, nil when there was nothing left to merge.
    def merge(group)
      Image.transaction do
        unchanged = lock_unchanged(group)
        next unless unchanged.many?

        keeper, *duplicates = unchanged.map { |candidate| Image.find(candidate.image_id) }
        move_variants(keeper, duplicates)
        replace_references(keeper, duplicates)
        duplicates.each(&:deleted!)

        unchanged
      end
    end

    # Someone may have changed or deleted an image after its file has been read.
    def lock_unchanged(group)
      statuses = Image.where(id: group.map(&:image_id)).order(:id).lock.pluck(:id, :status).to_h
      blob_ids = attachments.where(record_id: statuses.keys).pluck(:record_id, :blob_id).to_h

      group.select do |candidate|
        statuses[candidate.image_id] == candidate.status && blob_ids[candidate.image_id] == candidate.blob_id
      end
    end

    # The kept image can have only one variant for each tag. The variants in excess are merged as well.
    def move_variants(keeper, duplicates)
      Image.where(original_id: [keeper, *duplicates].map(&:id)).order(:id).group_by(&:tag).each_value do |variants|
        kept = variants.find { |variant| variant.original_id == keeper.id } || variants.first
        others = variants - [kept]

        kept.update!(original: keeper)
        kept.active! if others.any?(&:active?) && !kept.active?
        replace_references(kept, others)
        others.each(&:deleted!)
      end
    end

    def replace_references(keeper, duplicates)
      ImageToRecord.where(image_id: [keeper, *duplicates].map(&:id)).order(:position, :id)
                   .group_by { |link| [link.record_type, link.record_id] }.each_value do |first, *others|
        # A record can't have the same image twice.
        others.each(&:destroy!)
        first.update_columns(image_id: keeper.id, updated_at: Time.current) if first.image_id != keeper.id # rubocop:disable Rails/SkipsModelValidations
      end

      Log::ImagePixel.where(image_id: duplicates.map(&:id)).update_all(image_id: keeper.id) # rubocop:disable Rails/SkipsModelValidations
    end

    def print_dry_run(groups)
      msg = <<~MSG
        Running in dry run mode. Please provide dry_run: false to actually mark images as deleted.

        Images: #{Image.visible.count}
        Groups of duplicated images: #{groups.count}
        Images to be marked as deleted (#{groups.sum { |group| group.size - 1 }})
        Possible duplicates skipped because the file is missing (#{unreadable_ids.count})

      MSG
      msg += groups.sort_by { |group| -group.size }.map { |group| dry_run_message(*group) }.join

      puts msg # rubocop:disable Rails/Output
      Rails.logger.warn msg
    end

    def dry_run_message(keeper, *duplicates)
      "#{keeper.filename}: keep #{keeper.image_id}, mark as deleted #{duplicates.map(&:image_id).join(", ")}\n"
    end
  end
end
