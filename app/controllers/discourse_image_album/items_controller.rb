# frozen_string_literal: true

module ::DiscourseImageAlbum
  class ItemsController < ::ApplicationController
    requires_plugin ::DiscourseImageAlbum::PLUGIN_NAME

    before_action :ensure_logged_in
    before_action :ensure_plugin_enabled
    before_action :ensure_user_can_use_albums

    def index
      album = find_user_album(parse_id(params[:album_id]))
      return render_json_error(I18n.t("discourse_image_album.errors.album_not_found"), status: 404) unless album

      page = [params[:page].to_i, 1].max
      limit = [params[:limit].to_i, 50].max
      limit = 100 if limit > 100

      offset = (page - 1) * limit
      total_count = album.items.count

      items = album.items
                   .includes(upload: :optimized_images)
                   .order(id: :desc)
                   .offset(offset)
                   .limit(limit)

      serialized = ActiveModel::ArraySerializer.new(
        items,
        each_serializer: ImageAlbumItemSerializer
      ).as_json

      render json: {
        items: serialized,
        meta: {
          total_count: total_count,
          page: page,
          limit: limit,
          total_pages: (total_count.to_f / limit).ceil
        }
      }
    end

    def create
      RateLimiter.new(current_user, "image-album-add-item", 120, 1.minute).performed! unless current_user.staff?

      album = find_user_album(parse_id(params[:album_id]))
      return render_json_error(I18n.t("discourse_image_album.errors.album_not_found"), status: 404) unless album

      upload = nil
      if params[:upload_id].present?
        uid = parse_id(params[:upload_id])
        upload = Upload.find_by(id: uid) if uid
        if upload.blank? || !AccessControl.can_see_upload?(guardian, upload)
          return render_json_error(I18n.t("discourse_image_album.errors.upload_not_accessible"), status: 403)
        end
        unless AccessControl.supported_image_upload?(upload)
          return render_json_error(I18n.t("discourse_image_album.errors.no_valid_images"), status: 400)
        end
      end

      clean_image_url = params[:image_url].is_a?(String) ? params[:image_url].strip.presence : nil
      if upload.blank?
        unless SiteSetting.image_album_allow_external_hotlinks
          return render_json_error(I18n.t("discourse_image_album.errors.external_hotlinks_disabled"), status: 403)
        end
        unless AccessControl.valid_external_image_url?(clean_image_url)
          return render_json_error(I18n.t("discourse_image_album.errors.invalid_image_url"), status: 400)
        end
      end

      source_post = nil
      if params[:source_post_id].present?
        spid = parse_id(params[:source_post_id])
        candidate_post = Post.find_by(id: spid) if spid
        source_post = candidate_post if candidate_post && AccessControl.can_see_post?(guardian, candidate_post)
      end

      source_topic = nil
      if source_post.present?
        source_topic = source_post.topic
      elsif params[:source_topic_id].present?
        stid = parse_id(params[:source_topic_id])
        candidate_topic = Topic.find_by(id: stid) if stid
        source_topic = candidate_topic if candidate_topic && guardian.can_see?(candidate_topic)
      end

      owner = album.user
      saved_item = nil
      error_message = nil

      ActiveRecord::Base.transaction do
        owner.lock!
        album.reload

        existing = if upload.present?
          album.items.find_by(upload_id: upload.id)
        else
          album.items.find_by(image_url: clean_image_url)
        end

        if existing
          saved_item = existing
        else
          item = ImageAlbumItem.new(
            album_id: album.id,
            user_id: owner.id,
            upload_id: upload&.id,
            image_url: upload.present? ? upload.url : clean_image_url,
            title: params[:title].is_a?(String) ? params[:title].strip.truncate(255).presence : nil,
            source_post_id: source_post&.id,
            source_topic_id: source_topic&.id
          )

          if item.save
            saved_item = item
          else
            error_message = item.errors.full_messages.join(", ")
          end
        end
      end

      if error_message.present?
        render_json_error(error_message)
      else
        render_serialized(saved_item, ImageAlbumItemSerializer, root: "item")
      end
    end

    def save_from_post
      RateLimiter.new(current_user, "image-album-add-item", 120, 1.minute).performed! unless current_user.staff?

      album = find_user_album(parse_id(params[:album_id]))
      return render_json_error(I18n.t("discourse_image_album.errors.album_not_found"), status: 404) unless album

      image_url = params[:image_url].is_a?(String) ? params[:image_url].strip : ""
      thumbnail_url = params[:thumbnail_url].is_a?(String) ? params[:thumbnail_url].strip.presence : nil
      thumbnail_url = nil if thumbnail_url.present? && !AccessControl.valid_thumbnail_url?(thumbnail_url)

      post, post_inaccessible = resolve_visible_post(params[:post_id])
      if post_inaccessible
        return render_json_error(I18n.t("discourse_image_album.errors.unauthorized"), status: 403)
      end

      upload = find_upload_for_urls(image_url, thumbnail_url, post)

      if upload.present?
        unless AccessControl.can_see_upload?(guardian, upload, context_post: post)
          return render_json_error(I18n.t("discourse_image_album.errors.upload_not_accessible"), status: 403)
        end
        unless AccessControl.supported_image_upload?(upload)
          return render_json_error(I18n.t("discourse_image_album.errors.no_valid_images"), status: 400)
        end
      else
        unless SiteSetting.image_album_allow_external_hotlinks
          return render_json_error(I18n.t("discourse_image_album.errors.external_hotlinks_disabled"), status: 403)
        end
        unless AccessControl.valid_external_image_url?(image_url)
          return render_json_error(I18n.t("discourse_image_album.errors.invalid_image_url"), status: 400)
        end
      end

      owner = album.user
      title_param = params[:title].is_a?(String) ? params[:title].strip.truncate(255).presence : nil
      result_item = nil
      already_saved = false
      error_message = nil

      ActiveRecord::Base.transaction do
        owner.lock!
        album.reload

        existing = if upload.present?
          album.items.find_by(upload_id: upload.id)
        else
          album.items.find_by(image_url: image_url)
        end

        if existing
          result_item = existing
          already_saved = true
        else
          item = ImageAlbumItem.new(
            album_id: album.id,
            user_id: owner.id,
            upload_id: upload&.id,
            image_url: upload.present? ? upload.url : image_url,
            thumbnail_url: thumbnail_url,
            title: title_param || post&.topic&.title&.truncate(255),
            source_post_id: post&.id,
            source_topic_id: post&.topic_id
          )

          if item.save
            result_item = item
          else
            error_message = item.errors.full_messages.join(", ")
          end
        end
      end

      if error_message.present?
        render_json_error(error_message)
      elsif already_saved
        render json: {
          success: true,
          already_saved: true,
          album_name: album.name,
          item: ImageAlbumItemSerializer.new(result_item, root: false).as_json
        }
      else
        render json: {
          success: true,
          already_saved: false,
          item: ImageAlbumItemSerializer.new(result_item, root: false).as_json
        }
      end
    end

    def check
      RateLimiter.new(current_user, "image-album-check", 180, 1.minute).performed! unless current_user.staff?

      image_url = params[:image_url].is_a?(String) ? params[:image_url].strip : ""
      thumbnail_url = params[:thumbnail_url].is_a?(String) ? params[:thumbnail_url].strip.presence : nil

      post, _inaccessible = resolve_visible_post(params[:post_id])
      upload = find_upload_for_urls(image_url, thumbnail_url, post)

      if upload.present? && !AccessControl.can_see_upload?(guardian, upload, context_post: post)
        upload = nil
      end

      scope = ImageAlbumItem.joins(:album).where("image_album_items.user_id = ?", current_user.id)
      pg = ActiveRecord::Base.connection.adapter_name.match?(/PostgreSQL/i)

      if upload.present? && image_url.present?
        if pg
          scope = scope.where(
            "image_album_items.upload_id = ? OR (md5(image_album_items.image_url) = md5(?) AND image_album_items.image_url = ?)",
            upload.id,
            image_url,
            image_url
          )
        else
          scope = scope.where("image_album_items.upload_id = ? OR image_album_items.image_url = ?", upload.id, image_url)
        end
      elsif upload.present?
        scope = scope.where("image_album_items.upload_id = ?", upload.id)
      elsif image_url.present?
        if pg
          scope = scope.where("md5(image_album_items.image_url) = md5(?) AND image_album_items.image_url = ?", image_url, image_url)
        else
          scope = scope.where("image_album_items.image_url = ?", image_url)
        end
      else
        return render json: { already_saved: false, existing_albums: [] }
      end

      existing_albums = scope.distinct.pluck("image_albums.id", "image_albums.name").map do |id, name|
        { id: id, name: name }
      end

      render json: {
        already_saved: existing_albums.any?,
        existing_albums: existing_albums
      }
    end

    def move
      RateLimiter.new(current_user, "image-album-bulk", 30, 1.minute).performed! unless current_user.staff?

      target_album = find_user_album(parse_id(params[:target_album_id]))
      return render_json_error(I18n.t("discourse_image_album.errors.target_album_invalid"), status: 404) unless target_album

      item_ids = parse_id_array(params[:item_ids])
      return render_json_error(I18n.t("discourse_image_album.errors.item_not_found"), status: 404) if item_ids.empty?

      max_bulk = SiteSetting.image_album_max_bulk_selection.to_i
      if item_ids.length > max_bulk
        return render_json_error(I18n.t("discourse_image_album.errors.bulk_limit_exceeded", limit: max_bulk), status: 400)
      end

      owner = target_album.user
      moved_count = 0
      error_msg = nil
      error_status = 400

      ActiveRecord::Base.transaction do
        owner.lock!
        target_album.reload

        scope = ImageAlbumItem.where(id: item_ids)
        scope = scope.where(user_id: current_user.id) unless current_user.admin?

        items = scope.to_a
        if items.empty?
          error_msg = I18n.t("discourse_image_album.errors.item_not_found")
          error_status = 404
        elsif items.any? { |i| i.user_id != target_album.user_id }
          error_msg = I18n.t("discourse_image_album.errors.target_album_invalid")
          error_status = 400
        else
          items_to_move = items.reject { |i| i.album_id == target_album.id }
          if items_to_move.any?
            owner_quota = QuotaCalculator.for_user(owner)
            unless owner_quota.album_has_capacity?(target_album, items_to_move.length)
              error_msg = I18n.t("discourse_image_album.errors.album_quota_exceeded", limit: owner_quota.max_images_per_album)
              error_status = 422
            else
              old_album_ids = items_to_move.map(&:album_id).uniq
              ImageAlbumItem.where(id: items_to_move.map(&:id)).update_all(album_id: target_album.id, updated_at: Time.zone.now)
              ImageAlbum.reset_counters(target_album.id, :items)
              old_album_ids.each { |aid| ImageAlbum.reset_counters(aid, :items) }
              moved_count = items_to_move.length
            end
          end
        end
      end

      if error_msg.present?
        render_json_error(error_msg, status: error_status)
      else
        render json: { success: true, moved_count: moved_count }
      end
    end

    def destroy_multiple
      RateLimiter.new(current_user, "image-album-bulk", 30, 1.minute).performed! unless current_user.staff?

      item_ids = parse_id_array(params[:item_ids])
      return render_json_error(I18n.t("discourse_image_album.errors.item_not_found"), status: 404) if item_ids.empty?

      max_bulk = SiteSetting.image_album_max_bulk_selection.to_i
      if item_ids.length > max_bulk
        return render_json_error(I18n.t("discourse_image_album.errors.bulk_limit_exceeded", limit: max_bulk), status: 400)
      end

      scope = ImageAlbumItem.where(id: item_ids)
      scope = scope.where(user_id: current_user.id) unless current_user.admin?

      items = scope.to_a
      return render_json_error(I18n.t("discourse_image_album.errors.item_not_found"), status: 404) if items.empty?

      album_ids = items.map(&:album_id).uniq

      ActiveRecord::Base.transaction do
        ImageAlbumItem.where(id: items.map(&:id)).delete_all
        album_ids.each { |aid| ImageAlbum.reset_counters(aid, :items) }
      end

      render json: { success: true, deleted_count: items.length }
    end

    def destroy
      scope = ImageAlbumItem.where(id: parse_id(params[:id]))
      scope = scope.where(user_id: current_user.id) unless current_user.admin?

      item = scope.first
      return render_json_error(I18n.t("discourse_image_album.errors.item_not_found"), status: 404) unless item

      album_id = item.album_id
      item.destroy
      ImageAlbum.reset_counters(album_id, :items)

      render json: success_json
    end

    private

    def parse_id(value)
      return nil unless value.is_a?(Integer) || (value.is_a?(String) && value.match?(/\A\d+\z/))
      id = value.to_i
      id > 0 ? id : nil
    end

    def parse_id_array(raw)
      return [] unless raw.is_a?(Array)
      raw.filter_map { |v| parse_id(v) }.uniq
    end

    def resolve_visible_post(raw_post_id)
      return [nil, false] if raw_post_id.blank?
      pid = parse_id(raw_post_id)
      return [nil, true] unless pid
      post = Post.find_by(id: pid)
      return [nil, true] unless post && AccessControl.can_see_post?(guardian, post)
      [post, false]
    end

    def find_upload_for_urls(image_url, thumbnail_url, post)
      upload = Upload.get_from_url(image_url) if image_url.present?
      upload ||= Upload.get_from_url(thumbnail_url) if thumbnail_url.present?

      if upload.blank? && post.present?
        upload = post.uploads.find do |u|
          (image_url.present? && (image_url.include?(u.sha1) || image_url.include?(u.url))) ||
          (thumbnail_url.present? && (thumbnail_url.include?(u.sha1) || thumbnail_url.include?(u.url)))
        end
      end

      upload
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

    def find_user_album(album_id)
      return nil unless album_id
      scope = ImageAlbum.where(id: album_id)
      scope = scope.where(user_id: current_user.id) unless current_user.admin?
      scope.first
    end
  end
end
