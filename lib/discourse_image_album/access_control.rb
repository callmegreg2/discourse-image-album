# frozen_string_literal: true

require "uri"
require "erb"
require "ipaddr"

module ::DiscourseImageAlbum
  module AccessControl
    module_function

    MAX_URL_LENGTH = 2048
    BLOCKED_HOSTS = %w[
      localhost
      localhost.localdomain
      127.0.0.1
      0.0.0.0
      ::1
      169.254.169.254
      metadata.google.internal
    ].freeze

    def can_see_post?(guardian, post)
      return false if guardian.blank? || post.blank?
      guardian.can_see_post?(post)
    end

    def supported_image_upload?(upload)
      return false if upload.blank?

      filename = upload.original_filename.presence || "image.#{upload.extension}"
      return false if filename.blank?

      FileHelper.is_supported_image?(filename.to_s)
    end

    def can_see_upload?(guardian, upload, context_post: nil)
      return false if guardian.blank? || upload.blank?

      # If caller supplied a visible post and the upload actually belongs to it,
      # respect access_control_post (if any) and allow.
      if context_post.present? && can_see_post?(guardian, context_post)
        acp = upload.try(:access_control_post)
        if acp.present?
          return guardian.can_see_post?(acp)
        end

        if context_post.uploads.exists?(upload.id)
          return true
        end
      end

      # Secure uploads bind explicitly to an access_control_post
      acp = upload.try(:access_control_post)
      if acp.present?
        return guardian.can_see_post?(acp)
      end

      # Non-secure uploads attached to posts: user must be able to see at least one post
      if upload.respond_to?(:posts) && upload.posts.exists?
        return upload.posts.includes(:topic).order("posts.id DESC").limit(50).any? do |p|
          guardian.can_see_post?(p)
        end
      end

      # Unattached uploads (e.g. drafts / newly uploaded / direct test uploads)
      # are strictly private to the uploader
      upload.user_id == guardian.user&.id
    end

    def valid_external_image_url?(raw_url)
      return false if raw_url.blank?

      url = raw_url.to_s.strip
      return false if url.length > MAX_URL_LENGTH
      return false if url.match?(/[\s\u0000-\u001f<>'"`\\]/)

      # Support protocol-relative URLs during validation by checking over HTTPS
      candidate = url.start_with?("//") ? "https:#{url}" : url

      uri = URI.parse(candidate)
      return false unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)

      host = uri.host.to_s.downcase.delete_prefix("[").delete_suffix("]")
      return false if host.blank?
      return false if BLOCKED_HOSTS.include?(host)

      begin
        ip = IPAddr.new(host)
        return false if ip.private? || ip.loopback? || ip.link_local? || (ip.ipv4? && ip.to_s.start_with?("0."))
      rescue IPAddr::InvalidAddressError
        # Valid hostname
      end

      true
    rescue URI::InvalidURIError
      false
    end

    def valid_thumbnail_url?(raw_url)
      return false if raw_url.blank?

      url = raw_url.to_s.strip
      return false if url.length > MAX_URL_LENGTH
      return false if url.match?(/[\s\u0000-\u001f<>'"`\\]/)

      return true if url.start_with?("/uploads/", "/images/") && !url.include?("..")

      valid_external_image_url?(url)
    end

    def sanitize_markdown_text(text)
      text.to_s.gsub(/[\r\n\[\]<>]/, "").strip
    end

    def sanitize_markdown_url(url)
      url.to_s.strip.gsub(/[\r\n\s()<>'"`\\]/) { |c| ERB::Util.url_encode(c) }
    end
  end
end
