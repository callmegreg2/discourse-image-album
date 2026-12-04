# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseImageAlbum::ItemsController, type: :request do
  fab!(:user) { Fabricate(:user) }
  fab!(:album_a) { DiscourseImageAlbum::ImageAlbum.create!(user: user, name: "Album A") }
  fab!(:album_b) { DiscourseImageAlbum::ImageAlbum.create!(user: user, name: "Album B") }

  before do
    SiteSetting.image_album_enabled = true
    sign_in(user)
  end

  describe "POST /image-album/items/move" do
    it "moves items between albums and resets counter caches" do
      item1 = DiscourseImageAlbum::ImageAlbumItem.create!(album: album_a, user: user, image_url: "https://example.com/1.png")
      item2 = DiscourseImageAlbum::ImageAlbumItem.create!(album: album_a, user: user, image_url: "https://example.com/2.png")

      expect(album_a.reload.images_count).to eq(2)
      expect(album_b.reload.images_count).to eq(0)

      post "/image-album/items/move.json", params: {
        item_ids: [item1.id, item2.id],
        target_album_id: album_b.id,
      }

      expect(response.status).to eq(200)
      expect(album_a.reload.images_count).to eq(0)
      expect(album_b.reload.images_count).to eq(2)
      expect(item1.reload.album_id).to eq(album_b.id)
    end

    it "rejects moving items to an album owned by a different user" do
      other_user = Fabricate(:user)
      other_album = DiscourseImageAlbum::ImageAlbum.create!(user: other_user, name: "Other Album")
      item = DiscourseImageAlbum::ImageAlbumItem.create!(album: album_a, user: user, image_url: "https://example.com/item.png")

      post "/image-album/items/move.json", params: {
        item_ids: [item.id],
        target_album_id: other_album.id,
      }

      expect(response.status).to eq(404)
      expect(item.reload.album_id).to eq(album_a.id)
    end
  end

  describe "POST /image-album/items/delete" do
    it "deletes multiple items from album" do
      item1 = DiscourseImageAlbum::ImageAlbumItem.create!(album: album_a, user: user, image_url: "https://example.com/1.png")
      item2 = DiscourseImageAlbum::ImageAlbumItem.create!(album: album_a, user: user, image_url: "https://example.com/2.png")

      post "/image-album/items/delete.json", params: {
        item_ids: [item1.id],
      }

      expect(response.status).to eq(200)
      expect(album_a.reload.images_count).to eq(1)
      expect(DiscourseImageAlbum::ImageAlbumItem.find_by(id: item1.id)).to be_nil
    end

    it "enforces bulk selection limit on destroy_multiple" do
      SiteSetting.image_album_max_bulk_selection = 2
      post "/image-album/items/delete.json", params: {
        item_ids: [1, 2, 3],
      }
      expect(response.status).to eq(400)
    end
  end

  describe "security and rule enforcement" do
    it "blocks attaching another user's private unposted upload by upload_id" do
      other_user = Fabricate(:user)
      private_upload = Fabricate(:upload, user: other_user, original_filename: "secret.png")

      post "/image-album/albums/#{album_a.id}/items.json", params: {
        upload_id: private_upload.id,
      }

      expect(response.status).to eq(403)
      expect(album_a.reload.images_count).to eq(0)
    end

    it "enforces image_album_allow_external_hotlinks in items#create" do
      SiteSetting.image_album_allow_external_hotlinks = false

      post "/image-album/albums/#{album_a.id}/items.json", params: {
        image_url: "https://example.com/hotlink.png",
      }

      expect(response.status).to eq(403)
    end

    it "blocks saving from a post the user cannot view" do
      other_user = Fabricate(:user)
      pm_topic = Fabricate(:private_message_topic, user: other_user)
      pm_post = Fabricate(:post, topic: pm_topic, user: other_user)

      post "/image-album/items/save-from-post.json", params: {
        album_id: album_a.id,
        post_id: pm_post.id,
        image_url: "https://example.com/pm-photo.png",
      }

      expect(response.status).to eq(403)
    end
  end

  describe "GET /image-album/items/check" do
    it "returns existing albums containing the image" do
      DiscourseImageAlbum::ImageAlbumItem.create!(album: album_a, user: user, image_url: "https://example.com/check.png")

      get "/image-album/items/check.json", params: {
        image_url: "https://example.com/check.png",
      }

      expect(response.status).to eq(200)
      json = response.parsed_body
      expect(json["already_saved"]).to eq(true)
      expect(json["existing_albums"]).to be_an(Array)
      expect(json["existing_albums"].first["name"]).to eq("Album A")
    end

    it "returns false when image is not in any album" do
      get "/image-album/items/check.json", params: {
        image_url: "https://example.com/not-saved.png",
      }

      expect(response.status).to eq(200)
      json = response.parsed_body
      expect(json["already_saved"]).to eq(false)
      expect(json["existing_albums"]).to be_empty
    end
  end
end
