# frozen_string_literal: true

module Spotify
  # Finding a song and queueing it on the connected account's player.
  # Nothing found or queued is stored.
  class Player
    Song = Data.define(:uri, :title, :subtitle, :url, :art_url)

    class << self
      # @return [Array<Song>]
      def search(query)
        with_token { |token| Client.search(token, query) }.map do |item|
          Song.new(uri: item['uri'], title: item['name'], url: item.dig('external_urls', 'spotify'),
                   **Item.credits(item))
        end
      end

      # Plays after the current song, on whichever device is playing.
      def queue(uri)
        with_token { |token| Client.add_to_queue(token, uri) }
      end

      private

      def with_token
        connection = SpotifyConnection.current
        raise Client::InvalidGrant, 'Spotify is not connected' unless connection

        yield connection.fresh_access_token!
      rescue Client::InvalidGrant
        connection&.require_reauthorization!
        raise
      rescue Client::Unauthorized
        connection.forget_access_token!
        raise
      end
    end
  end
end
