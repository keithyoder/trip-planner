# frozen_string_literal: true

module Spotify
  # The store behind the song rate limits. Rails' rate_limit keeps hold of the
  # store it was given when the class loaded; this looks up Rails.cache each time.
  module CacheCounter
    def self.increment(...)
      Rails.cache.increment(...)
    end
  end
end
