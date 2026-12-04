# frozen_string_literal: true
# name: discourse-image-album
# about: Personal photo album system for Discourse users with sub-albums, composer integration, 1-click photo saving, bulk management, and comprehensive admin quotas.
# version: 0.1.15-alpha
# authors: AI Assistant & callmegreg2
# url: https://github.com/callmegreg2/discourse-image-album
# required_version: 2.7.0

enabled_site_setting :image_album_enabled

register_asset "stylesheets/common/discourse-image-album.scss"

register_svg_icon "images"
register_svg_icon "folder"
register_svg_icon "folder-plus"
register_svg_icon "folder-open"
register_svg_icon "download"
register_svg_icon "cloud-arrow-down"
register_svg_icon "arrow-right"
register_svg_icon "trash-can"
register_svg_icon "star"
register_svg_icon "bookmark"
register_svg_icon "plus"
register_svg_icon "layer-group"
register_svg_icon "check"
register_svg_icon "eye"
register_svg_icon "xmark"
register_svg_icon "pencil"
register_svg_icon "circle-info"

after_initialize do
  require_relative "lib/discourse_image_album/engine"
  require_relative "lib/discourse_image_album/access_control"
  require_relative "lib/discourse_image_album/quota_calculator"
  require_relative "lib/discourse_image_album/zip_exporter"
  require_relative "app/models/discourse_image_album/image_album"
  require_relative "app/models/discourse_image_album/image_album_item"
  require_relative "app/models/discourse_image_album/image_album_user_override"
  require_relative "app/serializers/discourse_image_album/image_album_serializer"
  require_relative "app/serializers/discourse_image_album/image_album_item_serializer"
  require_relative "app/serializers/discourse_image_album/user_album_quota_serializer"
  require_relative "app/controllers/discourse_image_album/albums_controller"
  require_relative "app/controllers/discourse_image_album/items_controller"
  require_relative "app/controllers/discourse_image_album/admin_controller"
  require_relative "config/routes"

  Discourse::Application.routes.append do
    mount ::DiscourseImageAlbum::Engine, at: "/image-album"
  end

  add_to_serializer(:current_user, :can_use_image_albums) do
    return false unless object && SiteSetting.image_album_enabled
    ::DiscourseImageAlbum::QuotaCalculator.for_user(object).can_use_albums?
  end

  # Cleanup orphaned albums, items, and quota overrides when a user is hard-deleted from Discourse
  DiscourseEvent.on(:user_destroyed) do |user|
    next unless user&.id
    ::DiscourseImageAlbum::ImageAlbumItem.where(user_id: user.id).delete_all
    ::DiscourseImageAlbum::ImageAlbum.where(user_id: user.id).delete_all
    ::DiscourseImageAlbum::ImageAlbumUserOverride.where(user_id: user.id).delete_all
  end
end
