# frozen_string_literal: true

module CleanupDatabase
  # Merges tags, ingredients and allergens that are completely identical: one is kept, all the references to the others
  # are moved to it, and the others are marked as "deleted".
  #
  # Two items are identical when they have the same type and the same:
  # - attributes (status, color, other), see IGNORED_ATTRIBUTES for the ones not compared;
  # - texts (name, description) in every language, compared exactly. A blank text is the same as a missing one;
  # - images, in the same order, see ImageFingerprint.
  #
  # Which one is kept: an item used by a dish if there is any, otherwise the oldest one.
  #
  # Each item is merged in its own transaction, so progress is saved while running.
  # It can be interrupted at any time and run again: it will continue with what is left.
  #
  # Usage from rails console:
  #   CleanupDatabase::MergeIdenticalMenuItems.run!(dry_run: true) # put dry_run: false to actually make changes
  class MergeIdenticalMenuItems < ActiveInteraction::Base # rubocop:disable Metrics/ClassLength
    # { model => [join model, foreign key] }
    MODELS = {
      Menu::Tag => [Menu::TagsInDish, :menu_tag_id],
      Menu::Ingredient => [Menu::IngredientsInDish, :menu_ingredient_id],
      Menu::Allergen => [Menu::AllergensInDish, :menu_allergen_id]
    }.freeze

    # They identify the record, they don't describe it. member_id is the id in the old website.
    IGNORED_ATTRIBUTES = %w[id member_id created_at updated_at].freeze

    TextTranslation = Mobility::Backends::ActiveRecord::KeyValue::TextTranslation

    boolean :dry_run, default: true

    # @return [Hash] { model name => { id of the merged item => id of the kept item } }
    def execute
      MODELS.keys.to_h do |model|
        merges = find_merges(model)
        dry_run ? print_dry_run(model, merges) : merges = merges.select { |id, kept_id| merge(model, id, kept_id) }

        [model.name, merges]
      end
    end

    private

    # @return [Hash] { id of the item to merge => id of the item to keep }
    def find_merges(model)
      used = used_ids(model)

      identical_groups(model).each_with_object({}) do |ids, merges|
        kept_id, *others = ids.sort_by { |id| [used.include?(id) ? 0 : 1, id] }
        others.each { |id| merges[id] = kept_id }
      end
    end

    # Images are the slow part to compare: only look at them for items that are already equal in everything else.
    # @return [Array<Array<Integer>>]
    def identical_groups(model)
      group_ids(data_keys(model, model.visible)).flat_map do |ids|
        images = images_keys(model, ids)
        group_ids(ids.index_with { |id| images[id] })
      end
    end

    # @param [Hash] keys { id => key }
    # @return [Array<Array<Integer>>] ids having the same key, only when there are at least two.
    def group_ids(keys)
      keys.keys.group_by { |id| keys[id] }.values.select(&:many?)
    end

    # @return [Hash] { id => everything but the images }
    def data_keys(model, items)
      items = items.to_a
      texts = texts_by_id(model, items.map(&:id))

      items.to_h { |item| [item.id, [item.attributes.except(*IGNORED_ATTRIBUTES), texts[item.id]]] }
    end

    # @return [Hash] { id => { [key, locale] => text } }
    def texts_by_id(model, ids)
      TextTranslation.where(translatable_type: model.name, translatable_id: ids)
                     .pluck(:translatable_id, :key, :locale, :value)
                     .each_with_object(Hash.new { |hash, id| hash[id] = {} }) do |(id, key, locale, value), texts|
        texts[id][[key, locale]] = value if value.present?
      end
    end

    # @return [Hash] { id => list of image keys }
    def images_keys(model, ids)
      keys = Hash.new { |hash, id| hash[id] = [] }

      ImageToRecord.where(record_type: model.name, record_id: ids).includes(:image).order(:position, :id).each do |link|
        keys[link.record_id] << image_key(link.image)
      end

      keys
    end

    # Images are the same when they have the same file, filename and status, see ImageFingerprint.
    # When the file is missing there is nothing to compare, so the image is only equal to itself.
    def image_key(image)
      @image_keys ||= {}
      @image_keys[image.id] ||= ImageFingerprint.run!(image:) || [:id, image.id]
    end

    # Ids of the items used by at least one dish that is not deleted.
    def used_ids(model)
      join_model, foreign_key = MODELS.fetch(model)

      join_model.where(menu_dish_id: Menu::Dish.visible.select(:id)).distinct.pluck(foreign_key).to_set
    end

    # @return [Boolean] true if merged
    def merge(model, id, kept_id)
      model.transaction do
        # Locking also prevents adding the item to a dish in the meantime.
        items = model.visible.where(id: [id, kept_id]).order(:id).lock.to_a

        still_identical?(model, items) && merge_into(items.find { |item| item.id == id }, kept_id)
      end
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error("#{self.class.name}: cannot merge #{model.name} #{id} into #{kept_id}: #{e.message}")
      false
    end

    def merge_into(item, kept_id)
      dish_ids = move_references(item.class, item.id, kept_id)
      item.deleted!

      Rails.logger.info("#{self.class.name}: merged #{item.class.name} #{item.id} into #{kept_id}, dishes: #{dish_ids}")
      true
    end

    # Someone may have edited the items since they were compared.
    def still_identical?(model, items)
      return false unless items.size == 2

      ids = items.map(&:id)
      images = images_keys(model, ids)

      data_keys(model, items).values.uniq.one? && images[ids.first] == images[ids.last]
    end

    # Includes the references from deleted dishes.
    # @return [Array<Integer>] ids of the dishes that were using the item.
    def move_references(model, id, kept_id)
      join_model, foreign_key = MODELS.fetch(model)
      links = join_model.where(foreign_key => id)
      dish_ids = links.order(:menu_dish_id).pluck(:menu_dish_id)
      Menu::Dish.where(id: dish_ids).order(:id).lock.load

      links.find_each do |link|
        kept_link = join_model.find_by(menu_dish_id: link.menu_dish_id, foreign_key => kept_id)
        kept_link ? merge_links(link, kept_link) : link.update!(foreign_key => kept_id)
      end

      dish_ids
    end

    # The dish has both items: only one link can stay, in the first of the two positions.
    def merge_links(link, kept_link)
      index = [link.index, kept_link.index].min
      link.destroy!
      kept_link.update!(index:)

      # Indexes must be without gaps, see #assign_valid_index of the join models.
      link.class.where(menu_dish_id: link.menu_dish_id).order(:index).each_with_index do |item, new_index|
        item.update!(index: new_index) if item.index != new_index
      end
    end

    def print_dry_run(model, merges) # rubocop:disable Metrics/AbcSize
      names = model.where(id: merges.values).to_h { |item| [item.id, item.name] }
      lines = merges.keys.group_by { |id| merges[id] }.map do |kept_id, ids|
        "  #{names[kept_id]}: keep #{kept_id}, merge #{ids.join(", ")}\n"
      end

      msg = "[DRY RUN, put dry_run: false to actually make changes] " \
            "#{model.model_name.human.pluralize} to be merged: #{merges.count}\n#{lines.join}"

      puts msg # rubocop:disable Rails/Output
      Rails.logger.warn msg
    end
  end
end
