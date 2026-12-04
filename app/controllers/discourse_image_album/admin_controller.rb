# frozen_string_literal: true

module ::DiscourseImageAlbum
  class AdminController < ::ApplicationController
    requires_plugin ::DiscourseImageAlbum::PLUGIN_NAME

    before_action :ensure_logged_in
    before_action :ensure_admin

    def index
      scope = ImageAlbumUserOverride.includes(:user)
      if params[:user_id].present?
        uid = parse_id(params[:user_id])
        return render_json_error("Invalid user_id", status: 400) unless uid
        scope = scope.where(user_id: uid)
      end

      overrides = scope.all
      data = overrides.map do |ov|
        {
          user_id: ov.user_id,
          username: ov.user&.username,
          avatar_template: ov.user&.avatar_template,
          max_images: ov.max_images,
          max_disk_mb: ov.max_disk_mb,
          can_download_zip: ov.can_download_zip,
          updated_at: ov.updated_at
        }
      end

      render json: { overrides: data }
    end

    def show
      uid = parse_id(params[:user_id] || params[:id])
      user = uid ? User.find_by(id: uid) : nil
      return render_json_error("User not found", status: 404) unless user

      override = ImageAlbumUserOverride.find_by(user_id: user.id)
      quota = QuotaCalculator.for_user(user).to_h

      render json: {
        user_id: user.id,
        username: user.username,
        custom_quotas_enabled: SiteSetting.image_album_allow_admin_custom_quotas,
        override: override ? {
          max_images: override.max_images,
          max_disk_mb: override.max_disk_mb,
          can_download_zip: override.can_download_zip
        } : nil,
        quota: quota
      }
    end

    def save_override
      user = if params[:user_id].present?
        uid = parse_id(params[:user_id])
        uid ? User.find_by(id: uid) : nil
      elsif params[:username].is_a?(String) && params[:username].present?
        User.find_by_username(params[:username])
      end

      return render_json_error("User not found", status: 404) unless user

      override_params = params.permit(:max_images, :max_disk_mb, :can_download_zip)

      max_images_val, valid_images = parse_optional_non_neg_int(override_params[:max_images])
      max_disk_val, valid_disk = parse_optional_non_neg_int(override_params[:max_disk_mb])
      unless valid_images && valid_disk
        return render_json_error(I18n.t("discourse_image_album.errors.invalid_number"), status: 400)
      end

      override = ImageAlbumUserOverride.find_or_initialize_by(user_id: user.id)
      override.max_images = max_images_val
      override.max_disk_mb = max_disk_val

      if override_params.key?(:can_download_zip)
        val = override_params[:can_download_zip]
        override.can_download_zip = (val.nil? || val === "") ? nil : (val.to_s == "true")
      end

      if override.save
        StaffActionLogger.new(current_user).log_custom(
          "image_album_override_saved",
          target_username: user.username,
          target_user_id: user.id,
          max_images: override.max_images,
          max_disk_mb: override.max_disk_mb,
          can_download_zip: override.can_download_zip
        )

        render json: {
          success: true,
          override: {
            user_id: user.id,
            username: user.username,
            max_images: override.max_images,
            max_disk_mb: override.max_disk_mb,
            can_download_zip: override.can_download_zip
          }
        }
      else
        render_json_error(override.errors.full_messages.join(", "))
      end
    end

    def delete_override
      uid = parse_id(params[:user_id])
      override = uid ? ImageAlbumUserOverride.find_by(user_id: uid) : nil
      if override
        target_user = override.user
        override.destroy
        StaffActionLogger.new(current_user).log_custom(
          "image_album_override_deleted",
          target_username: target_user&.username,
          target_user_id: uid
        )
      end
      render json: success_json
    end

    private

    def parse_id(value)
      return nil unless value.is_a?(Integer) || (value.is_a?(String) && value.match?(/\A\d+\z/))
      id = value.to_i
      id > 0 ? id : nil
    end

    def parse_optional_non_neg_int(value)
      return [nil, true] if value.nil? || (value.is_a?(String) && value.strip.empty?)
      return [value, value >= 0] if value.is_a?(Integer)
      if value.is_a?(String) && value.strip.match?(/\A\d+\z/)
        return [value.strip.to_i, true]
      end
      [nil, false]
    end
  end
end
