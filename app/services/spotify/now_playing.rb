# frozen_string_literal: true

module Spotify
  # What the connected account is playing, for every visitor at once. Spotify is
  # asked at most once per CHECK_INTERVAL for the whole site, and only while
  # someone is watching. The answer is held briefly in the cache and never stored.
  class NowPlaying
    CHECK_INTERVAL = 30.seconds
    # Spotify needs a moment before an added song shows in its queue.
    SETTLE_TIME = 1.second
    CACHE_KEY = 'spotify/now_playing'
    # If checks start failing (or the car goes offline) the song drops off soon.
    CACHE_TTL = 90.seconds
    # How much of Spotify's queue is shown.
    UPCOMING = 5

    Track = Data.define(:title, :subtitle, :url, :art_url, :ends_at, :upcoming)
    Upcoming = Data.define(:title, :subtitle, :url)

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

      # Something we did changed the queue: don't wait out the interval.
      def expire!
        SpotifyConnection.current&.expedite_check!(SETTLE_TIME, CHECK_INTERVAL)
      end

      private

      def check(connection)
        remember(song_with_queue(connection.fresh_access_token!))
      rescue Client::InvalidGrant => e
        sign_in_ended(connection, e)
      rescue Client::RateLimited => e
        connection.postpone_checks!(e.retry_after)
        Rails.logger.warn("[Spotify] #{e.message}")
      rescue Client::Unauthorized
        connection.forget_access_token!
        raise
      end

      def song_with_queue(token)
        track = track_from(Client.currently_playing(token))
        track&.with(upcoming: upcoming(token))
      end

      # A sign-in from before the queue was shown lacks the permission. That must
      # not take the current song down with it.
      def upcoming(token)
        Client.current_queue(token).fetch('queue').first(UPCOMING).map do |item|
          Upcoming.new(title: item['name'], url: item.dig('external_urls', 'spotify'),
                       subtitle: Item.credits(item)[:subtitle])
        end
      rescue Client::Unauthorized, Client::Forbidden => e
        Rails.logger.warn("[Spotify] Queue not shown (#{e.message}); sign in again at /spotify")
        []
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
                  ends_at: Time.current + remaining, upcoming: [], **Item.credits(item))
      end
    end
  end
end
