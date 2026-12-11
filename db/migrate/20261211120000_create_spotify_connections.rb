# frozen_string_literal: true

# The one Spotify account whose playback /follow shows. Only credentials and
# bookkeeping live here: Spotify's terms forbid storing what was played.
class CreateSpotifyConnections < ActiveRecord::Migration[8.1]
  def change
    create_table :spotify_connections do |t|
      t.text :refresh_token_ciphertext, null: false
      t.text :access_token_ciphertext
      t.datetime :access_token_expires_at
      t.datetime :authorized_at, null: false
      t.boolean :needs_reauthorization, null: false, default: false
      # Spotify may not be asked what is playing before this time.
      t.datetime :next_check_at
      t.timestamps
    end
  end
end
