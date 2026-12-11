# frozen_string_literal: true

module Spotify
  # How a track or podcast episode from Spotify is credited and pictured.
  module Item
    # Twice the 72px we show covers at, for retina screens.
    ART_WIDTH = 144

    class << self
      # A song is credited to its artists, a podcast episode to its show.
      def credits(item)
        if item['type'] == 'episode'
          { subtitle: item.dig('show', 'name'), art_url: art_url(item['images']) }
        else
          { subtitle: item['artists'].pluck('name').join(', '), art_url: art_url(item.dig('album', 'images')) }
        end
      end

      private

      # The smallest image still sharp at the size we show it.
      def art_url(images)
        sorted = Array(images).sort_by { |image| image['width'].to_i }
        (sorted.find { |image| image['width'].to_i >= ART_WIDTH } || sorted.last)&.fetch('url')
      end
    end
  end
end
