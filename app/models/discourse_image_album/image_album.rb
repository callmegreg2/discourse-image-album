# frozen_string_literal: true

module ::DiscourseImageAlbum
  class ImageAlbum < ::ActiveRecord::Base
    self.table_name = "image_albums"

    belongs_to :user
    belongs_to :parent, class_name: "::DiscourseImageAlbum::ImageAlbum", optional: true
    has_many :sub_albums, class_name: "::DiscourseImageAlbum::ImageAlbum", foreign_key: :parent_id, dependent: :destroy
    has_many :items, class_name: "::DiscourseImageAlbum::ImageAlbumItem", foreign_key: :album_id, dependent: :destroy

    attr_accessor :precomputed_depth

    validates :name, presence: true, length: { maximum: 120 }
    validate :validate_sub_albums_allowed
    validate :validate_parent_ownership
    validate :validate_not_circular
    validate :validate_album_depth
    validate :validate_user_album_limit, on: :create

    scope :root_albums, -> { where(parent_id: nil) }

    def depth
      return @precomputed_depth if @precomputed_depth.present?

      current = self
      level = 1
      visited = { id => true }
      while current&.parent_id.present?
        break if visited[current.parent_id]
        visited[current.parent_id] = true
        current = current.parent
        break if current.blank?
        level += 1
        break if level > 20 # Circuit breaker
      end
      level
    end

    def max_subtree_height
      return 0 if new_record?

      height = 0
      frontier = [id]
      visited = { id => true }
      while frontier.any?
        children = ImageAlbum.where(parent_id: frontier).pluck(:id).reject { |cid| visited[cid] }
        break if children.empty?

        children.each { |cid| visited[cid] = true }
        height += 1
        frontier = children
        break if height > 20
      end
      height
    end

    def all_descendant_ids
      ids = []
      visited = { id => true }
      to_check = sub_albums.pluck(:id).reject { |cid| visited[cid] }
      while to_check.any?
        to_check.each { |cid| visited[cid] = true }
        ids.concat(to_check)
        to_check = ImageAlbum.where(parent_id: to_check).pluck(:id).reject { |cid| visited[cid] }
      end
      ids
    end

    private

    def validate_sub_albums_allowed
      return if parent_id.blank?
      return if !new_record? && !parent_id_changed?

      unless SiteSetting.image_album_allow_sub_albums
        errors.add(:parent_id, I18n.t("discourse_image_album.errors.sub_albums_disabled"))
      end
    end

    def validate_parent_ownership
      return if parent_id.blank?

      p = parent
      if p.blank? || p.user_id != user_id
        errors.add(:parent_id, :invalid)
      end
    end

    def validate_not_circular
      return if parent_id.blank? || new_record?

      if parent_id == id || all_descendant_ids.include?(parent_id)
        errors.add(:parent_id, I18n.t("discourse_image_album.errors.cannot_move_into_self"))
      end
    end

    def validate_album_depth
      return if parent_id.blank?

      max_depth = SiteSetting.image_album_max_album_depth.to_i
      effective_depth = depth + (new_record? ? 0 : max_subtree_height)
      if effective_depth > max_depth
        errors.add(:base, I18n.t("discourse_image_album.errors.album_depth_exceeded", max_depth: max_depth))
      end
    end

    def validate_user_album_limit
      return if user.blank? || user.admin?

      max_albums = SiteSetting.image_album_max_albums_per_user.to_i
      current_count = ImageAlbum.where(user_id: user_id).count
      if current_count >= max_albums
        errors.add(:base, I18n.t("discourse_image_album.errors.album_limit_reached", limit: max_albums))
      end
    end
  end
end
