# frozen_string_literal: true

module Spotify
  # What the connected account is playing, for every visitor at once. Spotify is
  # asked at most once per CHECK_INTERVAL for the whole site, and only while
  # someone is watching. The answer is held briefly in the cache and never stored.
  class NowPlaying
    CHECK_INTERVAL = 30.seconds
    CACHE_KEY = 'spotify/now_playing'
    # If checks start failing (or the car goes offline) the song drops off soon.
    CACHE_TTL = 90.seconds

    Track = Data.define(:title, :subtitle, :url, :art_url, :ends_at)

    class << self
      # @return [Track, nil]
      def current
        connection = SpotifyConnection.current
        return if connection.nil? || connection.needs_reauthorization?

        check(connection) if connection.claim_check!(CHECK_INTERVAL)

        track = Rails.cache.read(CACHE_KEY)
        # A song that has ended stays only until the next check is due.
        track if track && Time.current <= track.ends_at + CHECK_INTERVAL
      end

      private

      def check(connection)
        remember(track_from(Client.currently_playing(connection.fresh_access_token!)))
      rescue Client::InvalidGrant => e
        sign_in_ended(connection, e)
      rescue Client::RateLimited => e
        connection.postpone_checks!(e.retry_after)
        Rails.logger.warn("[Spotify] #{e.message}")
      rescue Client::Unauthorized
        connection.forget_access_token!
        raise
      end

      def remember(track)
        return Rails.cache.delete(CACHE_KEY) unless track

        Rails.cache.write(CACHE_KEY, track, expires_in: CACHE_TTL)
      end

      def sign_in_ended(connection, error)
        connection.require_reauthorization!
        remember(nil)
        Rails.logger.error("[Spotify] #{error.message}; sign in again at /spotify")
      end

      def track_from(payload)
        item = payload && payload['is_playing'] && payload['item']
        return unless item

        remaining = (item['duration_ms'] - payload['progress_ms'].to_i) / 1000.0
        Track.new(title: item['name'], url: item.dig('external_urls', 'spotify'),
                  ends_at: Time.current + remaining, **credits(item))
      end

      # A song is credited to its artists, a podcast episode to its show.
      def credits(item)
        if item['type'] == 'episode'
          { subtitle: item.dig('show', 'name'), art_url: art_url(item['images']) }
        else
          { subtitle: item['artists'].pluck('name').join(', '), art_url: art_url(item.dig('album', 'images')) }
        end
      end

      # The smallest image still sharp at the size we show it (72px on a retina screen).
      def art_url(images)
        sorted = Array(images).sort_by { |image| image['width'].to_i }
        (sorted.find { |image| image['width'].to_i >= 144 } || sorted.last)&.fetch('url')
      end
    end
  end
end
