# frozen_string_literal: true

require 'net/http'
require 'fileutils'
require 'securerandom'

module Renderer
  module Map
    # Basemaps from our own map server (ops/map-render: TileServer GL drawing
    # OpenStreetMap data). Each map is two static images of the same view: the
    # ground and roads, and the names on a see-through layer, so that the route
    # can be drawn between them. Used instead of TileMosaicFetcher when
    # MAP_SERVER_URL is set, and returns the same Result.
    #
    # == Usage
    #
    #   Renderer::Map::TileServerFetcher.new(
    #     base_url: 'http://localhost:8080',
    #     lon_min: -37.4, lon_max: -35.4, lat_min: -11.1, lat_max: -9.5,
    #     width_pt: 720, height_pt: 540
    #   ).fetch
    class TileServerFetcher
      BASE_STYLE = 'atlas-base'
      LABELS_STYLE = 'atlas-labels'
      # Logical pixels per PDF point. The style sizes labels in logical pixels,
      # so this is the dial for printed label size: at 1.5, a 12px label prints
      # at 8pt. Higher means smaller labels and more detail.
      PIXELS_PER_POINT = 1.5
      # Image pixels per logical pixel: 1.5 x 3 x 72 = 324 dpi on paper.
      IMAGE_SCALE = 3
      # maxSize in ops/map-render/setup.sh.
      MAX_IMAGE_SIDE = 4096
      ATTRIBUTION = 'Map data © OpenStreetMap contributors · openstreetmap.org/copyright'
      OPEN_TIMEOUT = 5
      READ_TIMEOUT = 120
      PNG_SIGNATURE = "\x89PNG".b.freeze
      NETWORK_ERRORS = [IOError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError].freeze

      def initialize(base_url:, lon_min:, lon_max:, lat_min:, lat_max:, width_pt:, height_pt:)
        @base_url = base_url.chomp('/')
        @lon_min = lon_min
        @lon_max = lon_max
        @lat_min = lat_min
        @lat_max = lat_max
        @width = (width_pt * PIXELS_PER_POINT).round
        @height = (height_pt * PIXELS_PER_POINT).round
      end

      # @return [TileMosaicFetcher::Result] pixel sizes and crop origin are in
      #   logical pixels, the unit of the returned mercator
      # @raise [TileMosaicFetcher::FetchError]
      def fetch
        if [@width, @height].max * IMAGE_SCALE > MAX_IMAGE_SIDE
          raise TileMosaicFetcher::FetchError,
                "Map of #{@width}x#{@height} at #{IMAGE_SCALE}x is larger than #{MAX_IMAGE_SIDE} pixels"
        end

        zoom, lon, lat = viewport
        base_path = save(download(BASE_STYLE, zoom, lon, lat))
        labels_path = save(download(LABELS_STYLE, zoom, lon, lat))

        mercator = WebMercator.new(zoom)
        center_x, center_y = mercator.lonlat_to_pixel(lon, lat)

        TileMosaicFetcher::Result.new(
          image_path: base_path, labels_path: labels_path, pixel_width: @width, pixel_height: @height, mercator: mercator,
          crop_origin: [center_x - (@width / 2.0), center_y - (@height / 2.0)], attribution: ATTRIBUTION,
          route_style: :highlighter
        )
      end

      private

      # The server takes a center and a zoom, not a box: the largest (fractional)
      # zoom that still shows the whole box, centered on the box as drawn in Web
      # Mercator, which is not quite its middle latitude.
      def viewport
        world = WebMercator.new(0)
        west, north = world.lonlat_to_pixel(@lon_min, @lat_max)
        east, south = world.lonlat_to_pixel(@lon_max, @lat_min)

        zoom = Math.log2([@width / (east - west), @height / (south - north)].min).floor(6)
        x = (west + east) / 2.0 / WebMercator::TILE_SIZE
        y = (north + south) / 2.0 / WebMercator::TILE_SIZE
        lon = (x * 360.0) - 180.0
        lat = Math.atan(Math.sinh(Math::PI * (1 - (2 * y)))) * 180.0 / Math::PI

        # Rounded here so the overlay is aligned to exactly what is requested.
        [zoom, lon.round(7), lat.round(7)]
      end

      def download(style, zoom, lon, lat)
        uri = URI(format('%<base>s/styles/%<style>s/static/%<lon>.7f,%<lat>.7f,%<zoom>.6f/%<w>dx%<h>d@%<scale>dx.png',
                         base: @base_url, style: style, lon: lon, lat: lat, zoom: zoom,
                         w: @width, h: @height, scale: IMAGE_SCALE))
        response = request(uri)

        unless response.is_a?(Net::HTTPSuccess) && response.body.to_s.b.start_with?(PNG_SIGNATURE)
          raise TileMosaicFetcher::FetchError,
                "Map server returned HTTP #{response.code}: #{response.body.to_s.scrub.strip.truncate(200)}"
        end

        response.body
      end

      def request(uri)
        options = { use_ssl: uri.scheme == 'https', open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT }

        Net::HTTP.start(uri.host, uri.port, **options) { |http| http.get(uri.request_uri) }
      rescue *NETWORK_ERRORS => e
        raise TileMosaicFetcher::FetchError,
              "Map server at #{uri.host}:#{uri.port} could not be reached (#{e.class})"
      end

      def save(image)
        FileUtils.mkdir_p(TileMosaicFetcher::SCRATCH_DIR)
        path = TileMosaicFetcher::SCRATCH_DIR.join("#{SecureRandom.hex(8)}.png").to_s
        File.binwrite(path, image)
        path
      end
    end
  end
end
