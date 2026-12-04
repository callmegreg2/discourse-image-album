# frozen_string_literal: true

require "tempfile"

module ::DiscourseImageAlbum
  class ZipExporter
    MAX_EXPORT_IMAGES = 500
    MAX_EXPORT_BYTES = 500 * 1024 * 1024 # 500 MB uncompressed limit
    MAX_SINGLE_FILE_BYTES = 25 * 1024 * 1024 # 25 MB per file cap

    def self.export(album, guardian: nil)
      new(album, guardian: guardian).generate
    end

    attr_reader :album, :guardian

    def initialize(album, guardian: nil)
      @album = album
      @guardian = guardian
    end

    def generate
      begin
        require "zip"
      rescue LoadError
        Rails.logger.warn("[DiscourseImageAlbum] rubyzip gem not available")
        return nil
      end

      temp_zip = Tempfile.new(["album-#{album.id}-", ".zip"], binmode: true)

      Zip::File.open(temp_zip.path, Zip::File::CREATE) do |zipfile|
        index = 1
        total_bytes = 0

        album.items.includes(:upload).find_each do |item|
          break if index > MAX_EXPORT_IMAGES

          data = extract_image_bytes(item)
          if data.present?
            if (total_bytes + data.bytesize) > MAX_EXPORT_BYTES
              Rails.logger.warn("[DiscourseImageAlbum] Album #{album.id} ZIP export exceeded max bytes (#{MAX_EXPORT_BYTES})")
              data = nil
              break
            end

            total_bytes += data.bytesize
            filename = sanitized_filename(item, index)
            zipfile.get_output_stream(filename) { |os| os.write(data) }
            index += 1
            data = nil # Allow GC to reclaim memory immediately
          end
        end
      end

      # Close Ruby FD while keeping the file path alive until Tempfile object is GC'd
      temp_zip.close
      temp_zip
    rescue => e
      Rails.logger.error("[DiscourseImageAlbum] Error generating zip for album #{album.id}: #{e.message}")
      temp_zip&.close!
      nil
    end

    private

    def sanitized_filename(item, index)
      base = item.title.presence || item.original_filename.presence || "photo_#{index}"
      cleaned = base.gsub(/[^0-9A-Za-z.\-_]/, "_").squeeze("_")

      ext = File.extname(cleaned)
      stem = File.basename(cleaned, ext).truncate(100, omission: "")
      stem = "photo_#{index}" if stem.blank?

      if ext.blank?
        ext = item.upload&.extension.presence || ".jpg"
        ext = ".#{ext}" unless ext.start_with?(".")
      end

      "#{index.to_s.rjust(4, '0')}_#{stem}#{ext.truncate(12, omission: '')}"
    end

    def extract_image_bytes(item)
      if item.upload.present?
        upload = item.upload

        # Verify current user is still permitted to access this upload
        if guardian.present? && !AccessControl.can_see_upload?(guardian, upload)
          return nil
        end

        return nil if upload.filesize.to_i > MAX_SINGLE_FILE_BYTES

        if Discourse.store.has_been_uploaded?(upload.url)
          if Discourse.store.external?
            file = nil
            begin
              file = Discourse.store.download(upload)
              if file
                return nil if file.respond_to?(:size) && file.size.to_i > MAX_SINGLE_FILE_BYTES
                return file.read
              end
            rescue => e
              Rails.logger.warn("[DiscourseImageAlbum] Remote upload download failed: #{e.message}")
            ensure
              file.close if file.respond_to?(:close) && !file.closed?
            end
          else
            local_path = Discourse.store.path_for(upload)
            if local_path && File.exist?(local_path) && File.size(local_path) <= MAX_SINGLE_FILE_BYTES
              return File.binread(local_path)
            end
          end
        end

        # Never fall back to arbitrary HTTP fetch for Upload-backed items
        return nil
      end

      url = item.image_url.presence
      return nil if url.blank?

      full_url = UrlHelper.absolute(url)
      return nil unless AccessControl.valid_external_image_url?(full_url)

      tempfile = nil
      begin
        if defined?(FileHelper) && FileHelper.respond_to?(:download)
          tempfile = FileHelper.download(
            full_url,
            max_file_size: MAX_SINGLE_FILE_BYTES,
            tmp_file_name: "album-item-#{item.id}",
            follow_redirect: true
          )
          if tempfile && File.exist?(tempfile.path)
            if defined?(FastImage) && FastImage.type(tempfile.path).nil?
              Rails.logger.warn("[DiscourseImageAlbum] Skipping non-image response from #{full_url}")
              return nil
            end
            return File.binread(tempfile.path) if File.size(tempfile.path) <= MAX_SINGLE_FILE_BYTES
          end
        else
          fd = FinalDestination.new(full_url, max_redirects: 3)
          resolved_uri = fd.resolve
          if resolved_uri.present?
            response = FinalDestination::HTTP.get(resolved_uri)
            if response.is_a?(Net::HTTPSuccess) && response.body.bytesize <= MAX_SINGLE_FILE_BYTES
              content_type = response["content-type"].to_s.downcase
              return response.body if content_type.blank? || content_type.start_with?("image/")
            end
          end
        end
      rescue => e
        Rails.logger.warn("[DiscourseImageAlbum] URL download failed for #{full_url}: #{e.message}")
      ensure
        tempfile&.close! rescue nil
      end

      nil
    end
  end
end
