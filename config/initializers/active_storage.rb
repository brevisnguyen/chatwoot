# Allow audio attachments (call recordings, voice notes) to serve inline so the
# in-app <audio> player can stream them. Without this, ActiveStorage's blob model
# forces Content-Disposition: attachment for any MIME outside the default allowlist
# (images + PDF), which makes the browser download instead of play.
Rails.application.config.active_storage.content_types_allowed_inline += %w[
  audio/webm
  audio/ogg
  audio/mpeg
  audio/mp4
  audio/x-m4a
  audio/wav
  audio/x-wav
]

# Only thumbnail common web formats. The Rails default also includes TIFF, PSD,
# BMP, ICO, AVIF and HEIC, which libvips hands to heavier loaders (ImageMagick
# for PSD); a crafted file there pinned every CPU core inside Puma.
Rails.application.config.active_storage.variable_content_types = %w[
  image/png
  image/jpeg
  image/gif
  image/webp
]

# Blobs from public direct uploads carry a client-declared content type, and
# libvips picks its loader from the bytes, not that type. Check the real bytes
# and the pixel count from the header before decoding anything.
module ActiveStorageSafeImageTransformer
  MAX_PIXELS = 100_000_000

  private

  def process(file, format:)
    sniffed_type = File.open(file.path, 'rb') { |io| Marcel::Magic.by_magic(io)&.type }
    unless ActiveStorage.variable_content_types.include?(sniffed_type)
      raise ActiveStorage::InvariableError, "Refusing to transform #{sniffed_type || 'unknown'} content"
    end

    require 'vips' # image_processing loads ruby-vips lazily, on the first transform
    image = Vips::Image.new_from_file(file.path)
    raise ActiveStorage::InvariableError, "Refusing to transform #{image.width}x#{image.height} image" if image.width * image.height > MAX_PIXELS

    super
  end
end

module ActiveStorageDirectUploadMetadataFilter
  INTERNAL_METADATA_KEYS = %w[identified analyzed composed].freeze

  private

  def blob_args
    super.tap do |args|
      args[:metadata]&.except!(*INTERNAL_METADATA_KEYS, *INTERNAL_METADATA_KEYS.map(&:to_sym))
    end
  end
end

module ActiveStorageProxyRangeLimit
  STREAMING_MAX_RANGES = 1
  STREAMING_CHUNK_MAX_SIZE = 100.megabytes

  private

  def send_blob_byte_range_data(blob, range_header, disposition: nil)
    ranges = Rack::Utils.get_byte_ranges(range_header, blob.byte_size)
    return head(:range_not_satisfiable) unless valid_ranges?(ranges)

    super
  end

  def valid_ranges?(ranges)
    ranges.present? &&
      ranges.any?(&:present?) &&
      ranges.length <= STREAMING_MAX_RANGES &&
      ranges.sum { |range| range.end - range.begin } < STREAMING_CHUNK_MAX_SIZE
  end
end

# Block the default Rails direct-upload route. Dashboard and widget uploads both go
# through the scoped, authenticated /api/v1/... endpoints, so the bare route has no
# legitimate caller; leaving it open allows anonymous blob creation. Scoped subclasses
# call super and are exempt via the instance_of? check.
module ActiveStorageBareDirectUploadGuard
  extend ActiveSupport::Concern

  included do
    before_action :reject_bare_direct_upload
  end

  private

  def reject_bare_direct_upload
    head :forbidden if instance_of?(ActiveStorage::DirectUploadsController)
  end
end

Rails.application.config.to_prepare do
  unless ActiveStorage::DirectUploadsController < ActiveStorageDirectUploadMetadataFilter
    ActiveStorage::DirectUploadsController.prepend(ActiveStorageDirectUploadMetadataFilter)
  end

  unless ActiveStorage::DirectUploadsController.include?(ActiveStorageBareDirectUploadGuard)
    ActiveStorage::DirectUploadsController.include(ActiveStorageBareDirectUploadGuard)
  end

  ActiveStorage::Streaming.prepend(ActiveStorageProxyRangeLimit) unless ActiveStorage::Streaming < ActiveStorageProxyRangeLimit

  transformer = ActiveStorage::Transformers::ImageProcessingTransformer
  transformer.prepend(ActiveStorageSafeImageTransformer) unless transformer < ActiveStorageSafeImageTransformer
end
