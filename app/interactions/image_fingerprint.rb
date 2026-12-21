# frozen_string_literal: true

# Returns a value that is equal for two images only when they are duplicated:
# same file (SHA256 of the stored file, same content type), same filename (ignoring case), same status.
# Images with a key (e.g. the ones used in emails) are different from any other image.
#
# Returns nil when the file can't be found: two images without file must not be considered equal.
#
# Usage:
#   ImageFingerprint.run!(image:)
#   ImageFingerprint.run!(image:, match_filename: false) # Same, but the filename is ignored.
class ImageFingerprint < ActiveInteraction::Base
  record :image, class: Image

  boolean :match_filename, default: true

  # @return [Array, nil]
  def execute
    return nil unless image.attached_image.attached?

    [image.key, image.status, image.content_type, (image.filename.strip.downcase if match_filename), file_sha256]
  rescue ActiveStorage::FileNotFoundError
    nil
  end

  private

  # The file is read in chunks, so it's never entirely in memory.
  def file_sha256
    digest = Digest::SHA256.new
    image.attached_image.blob.download { |chunk| digest << chunk }
    digest.hexdigest
  end
end
