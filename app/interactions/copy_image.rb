# frozen_string_literal: true

class CopyImage < ActiveInteraction::Base
  record :old, class: Image
  record :current_user, class: User

  DONT_COPY_ATTRIBUTES = %w[id created_at updated_at].freeze

  def execute
    Log::ModelChange.with_current_user(current_user) do
      new = Image.new
      new.assign_attributes(old.attributes.except(*DONT_COPY_ATTRIBUTES))
      new.validate && new.save!
      new.attached_image.attach(copy_blob) if old.attached_image.attached?
      new
    end
  end

  private

  # Duplicates the stored file into a brand new blob.
  #
  # The old implementation used `old.file`, which downloaded the whole file into a Ruby String,
  # wrote it to a Tempfile that was never closed, and handed that IO to `attach`. When called
  # inside a transaction (e.g. while copying a whole menu), the upload is deferred until the outer
  # transaction commits, so every downloaded file was kept around until the end of the copy.
  #
  # Here the file is streamed to a temporary file (chunked download, never fully in memory), uploaded
  # right away as a new blob, and the temporary file is closed and deleted as soon as the block ends.
  def copy_blob
    old_blob = old.attached_image.blob

    old_blob.open do |tempfile|
      ActiveStorage::Blob.create_and_upload!(
        io: tempfile,
        filename: old_blob.filename,
        content_type: old_blob.content_type,
        # Same bytes as the original: reuse its metadata so it's not identified/analyzed again.
        metadata: old_blob.metadata,
        identify: false
      )
    end
  end
end
