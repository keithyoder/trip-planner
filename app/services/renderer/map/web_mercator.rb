# frozen_string_literal: true

module Renderer
  module Map
    # Converts between lon/lat and Web Mercator pixel space at a given zoom
    # level -- the projection standard XYZ map tiles use. Pixel y increases
    # *southward* (row 0 = north, matching image row order), which callers
    # must account for when mapping into a coordinate system where y
    # increases upward (like Prawn/PDF).
    class WebMercator
      TILE_SIZE = 256

      def initialize(zoom)
        @zoom = zoom
        @world_size = TILE_SIZE * (2**zoom)
      end

      # @return [[Float, Float]] pixel x, y in the full world map at this zoom
      def lonlat_to_pixel(lon, lat)
        x = (lon + 180.0) / 360.0 * @world_size
        lat_rad = lat * Math::PI / 180.0
        y = (1.0 - (Math.log(Math.tan(lat_rad) + (1.0 / Math.cos(lat_rad))) / Math::PI)) / 2.0 * @world_size
        [x, y]
      end
    end
  end
end
