# frozen_string_literal: true

module Spotify
  # Finding a song and queueing it on the connected account's player.
  # Nothing found or queued is stored.
  class Player
    Song = Data.define(:uri, :title, :subtitle, :url, :art_url)

    # The song is playing or already coming up.
    class Duplicate < Client::Error; end

    class << self
      # @return [Array<Song>]
      def search(query)
        with_token { |token| Client.search(token, query) }.map do |item|
          Song.new(uri: item['uri'], title: item['name'], url: item.dig('external_urls', 'spotify'),
                   **Item.credits(item))
        end
      end

      # Plays after the current song, on whichever device is playing. The title and
      # credit also catch the same song from another album, which has its own URI.
      # @raise [Duplicate]
      def queue(uri, title: nil, credit: nil)
        with_token do |token|
          raise Duplicate, 'Already playing or queued' if coming_up?(token, uri, [title, credit])

          Client.add_to_queue(token, uri)
        end
        NowPlaying.expire!
      end

      private

      # Asked afresh, not from the cache: someone may have added it seconds ago.
      def coming_up?(token, uri, name)
        player = Client.current_queue(token)
        [player['currently_playing'], *player['queue']].compact.any? do |item|
          item['uri'] == uri || [item['name'], Item.credits(item)[:subtitle]] == name
        end
      end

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
