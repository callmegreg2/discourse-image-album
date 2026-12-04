# frozen_string_literal: true

class HardenImageAlbumIndexes < ActiveRecord::Migration[6.1]
  def up
    if connection.adapter_name.match?(/PostgreSQL/i)
      execute <<~SQL
        CREATE INDEX IF NOT EXISTS idx_image_album_items_user_url_md5
        ON image_album_items (user_id, md5(image_url))
        WHERE image_url IS NOT NULL;
      SQL
    end
  end

  def down
    if connection.adapter_name.match?(/PostgreSQL/i)
      execute "DROP INDEX IF EXISTS idx_image_album_items_user_url_md5;"
    end
  end
end
