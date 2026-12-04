# frozen_string_literal: true

module ::DiscourseImageAlbum
  class AlbumsController < ::ApplicationController
    requires_plugin ::DiscourseImageAlbum::PLUGIN_NAME

    before_action :ensure_logged_in
    before_action :ensure_plugin_enabled
    before_action :ensure_user_can_use_albums
    before_action :find_album, only: [:show, :update, :destroy, :prepare_download, :download]

    def index
      target_user = current_user
      if current_user.admin? && params[:user_id].present?
        uid = parse_id(params[:user_id])
        target_user = (uid ? User.find_by(id: uid) : nil) || current_user
      end

      albums = ImageAlbum.where(user_id: target_user.id).includes(:sub_albums).order(:name).to_a
      precompute_album_depths(albums)

      render_serialized(albums, ImageAlbumSerializer, root: "albums")
    end

    def show
      render_serialized(@album, ImageAlbumSerializer, root: "album")
    end

    def create
      RateLimiter.new(current_user, "image-album-create", 30, 1.hour).performed! unless current_user.staff?

      album_params = params.permit(:name, :description, :parent_id)
      params.require(:name)

      parent_id = nil
      if album_params[:parent_id].present?
        parent_id = parse_id(album_params[:parent_id])
        return render_json_error(I18n.t("discourse_image_album.errors.target_album_invalid"), status: 400) unless parent_id
      end

      album = nil
      saved = false

      ActiveRecord::Base.transaction do
        current_user.lock!
        album = ImageAlbum.new(
          user_id: current_user.id,
          name: album_params[:name].to_s.strip,
          description: album_params[:description].to_s.strip.presence,
          parent_id: parent_id
        )
        saved = album.save
      end

      if saved
        render_serialized(album, ImageAlbumSerializer, root: "album")
      else
        render_json_error(album.errors.full_messages.join(", "))
      end
    end

    def update
      album_params = params.permit(:name, :description, :parent_id)
      params.require(:name)

      @album.name = album_params[:name].to_s.strip
      @album.description = album_params[:description].to_s.strip.presence if album_params.key?(:description)

      if album_params.key?(:parent_id)
        if album_params[:parent_id].blank?
          @album.parent_id = nil
        else
          pid = parse_id(album_params[:parent_id])
          return render_json_error(I18n.t("discourse_image_album.errors.target_album_invalid"), status: 400) unless pid
          @album.parent_id = pid
        end
      end

      saved = false
      ActiveRecord::Base.transaction do
        @album.user.lock!
        saved = @album.save
      end

      if saved
        render_serialized(@album, ImageAlbumSerializer, root: "album")
      else
        render_json_error(@album.errors.full_messages.join(", "))
      end
    end

    def destroy
      RateLimiter.new(current_user, "image-album-destroy", 30, 1.hour).performed! unless current_user.staff?

      all_ids = ([@album.id] + @album.all_descendant_ids).uniq
      ActiveRecord::Base.transaction do
        ImageAlbumItem.where(album_id: all_ids).delete_all
        ImageAlbum.where(id: all_ids).delete_all
      end

      render json: success_json
    end

    def prepare_download
      quota = QuotaCalculator.for_user(current_user)
      unless quota.can_download_zip?
        return render_json_error(I18n.t("discourse_image_album.errors.download_disabled"), status: 403)
      end

      # DoS protection: reject oversized albums before consuming rate limit
      if @album.images_count > ZipExporter::MAX_EXPORT_IMAGES
        return render_json_error(
          I18n.t("discourse_image_album.errors.download_album_too_large", max: ZipExporter::MAX_EXPORT_IMAGES),
          status: 400
        )
      end

      # Rate limiting: maximum 5 downloads per hour per user (staff bypass)
      RateLimiter.new(current_user, "image-album-download", 5, 1.hour).performed! unless current_user.staff?

      token = SecureRandom.urlsafe_base64(24)
      Discourse.cache.write(download_cache_key(token), @album.id, expires_in: 90.seconds)

      render json: {
        download_url: "#{Discourse.base_path}/image-album/albums/#{@album.id}/download?token=#{token}"
      }
    end

    def download
      quota = QuotaCalculator.for_user(current_user)
      unless quota.can_download_zip?
        return render_json_error(I18n.t("discourse_image_album.errors.download_disabled"), status: 403)
      end

      # Require single-use token minted via CSRF-protected POST prepare_download to prevent Cross-Site GET DoS
      token = params[:token].to_s
      cached_album_id = token.present? ? Discourse.cache.read(download_cache_key(token)) : nil
      if cached_album_id != @album.id
        return render_json_error(I18n.t("discourse_image_album.errors.invalid_download_token"), status: 403)
      end
      Discourse.cache.delete(download_cache_key(token))

      if @album.images_count > ZipExporter::MAX_EXPORT_IMAGES
        return render_json_error(
          I18n.t("discourse_image_album.errors.download_album_too_large", max: ZipExporter::MAX_EXPORT_IMAGES),
          status: 400
        )
      end

      zip_file = ZipExporter.export(@album, guardian: guardian)
      if zip_file && File.exist?(zip_file.path)
        @_zip_tempfile = zip_file
        safe_name = FileHelper.sanitize_filename(@album.name).presence || "album_#{@album.id}"
        send_file(
          zip_file.path,
          type: "application/zip",
          disposition: "attachment",
          filename: "#{safe_name}.zip"
        )
      else
        render_json_error("Failed to generate ZIP archive.")
      end
    end

    def quota
      quota_data = QuotaCalculator.for_user(current_user).to_h
      render json: { quota: quota_data }
    end

    private

    def download_cache_key(token)
      "image_album_dl:#{current_user.id}:#{token}"
    end

    def parse_id(value)
      return nil unless value.is_a?(Integer) || (value.is_a?(String) && value.match?(/\A\d+\z/))
      id = value.to_i
      id > 0 ? id : nil
    end

    def precompute_album_depths(albums)
      by_id = albums.index_by(&:id)
      albums.each do |alb|
        lvl = 1
        curr = alb
        visited = { alb.id => true }
        while curr.parent_id.present? && !visited[curr.parent_id]
          visited[curr.parent_id] = true
          curr = by_id[curr.parent_id]
          break unless curr
          lvl += 1
          break if lvl > 20
        end
        alb.precomputed_depth = lvl
      end
    end

    def ensure_plugin_enabled
      raise Discourse::NotFound unless SiteSetting.image_album_enabled
    end

    def ensure_user_can_use_albums
      quota = QuotaCalculator.for_user(current_user)
      unless quota.can_use_albums?
        render_json_error(
          I18n.t("discourse_image_album.errors.min_trust_level_required", level: SiteSetting.image_album_min_trust_level_to_use),
          status: 403
        )
      end
    end

    def find_album
      aid = parse_id(params[:id])
      unless aid
        return render_json_error(I18n.t("discourse_image_album.errors.album_not_found"), status: 404)
      end

      scope = ImageAlbum.where(id: aid)
      scope = scope.where(user_id: current_user.id) unless current_user.admin?

      @album = scope.first
      if @album.blank?
        render_json_error(I18n.t("discourse_image_album.errors.album_not_found"), status: 404)
      end
    end
  end
end
