# app/services/renderer/map/tile_mosaic_fetcher.rb
# frozen_string_literal: true

require 'net/http'
require 'fileutils'
require 'securerandom'
require 'mini_magick'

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

    # Fetches and stitches XYZ raster tiles covering a lon/lat bounding box
    # into one cropped image, using the same Stadia Maps "outdoors" style
    # already configured for the web app's Leaflet map (see map_manager.js) --
    # real road-hierarchy/terrain/label cartography, not hand-rolled styling.
    #
    # Returns enough information for a caller to draw a precisely-aligned
    # vector overlay on top: the saved image path, its pixel dimensions, and
    # the exact WebMercator + pixel origin the crop was taken from.
    #
    # == Usage
    #
    #   result = Renderer::Map::TileMosaicFetcher.new(
    #     lon_min: -45.2, lon_max: -44.6, lat_min: -20.5, lat_max: -19.8,
    #     target_width_px: 2400, target_height_px: 3150
    #   ).fetch
    #   result.image_path   # local path to the stitched, cropped PNG
    #   result.pixel_width  # actual cropped width (>= target, not exact)
    #   result.mercator     # WebMercator instance at the chosen zoom
    #   result.crop_origin  # [px, py] world-pixel coords of the crop's top-left
    #
    class TileMosaicFetcher
      # Same style the web app's maps use. The key comes from
      # STADIA_MAPS_API_KEY (.env, or .env.production on the server).
      TILE_URL_TEMPLATE = 'https://tiles.stadiamaps.com/tiles/osm_bright/%<z>d/%<x>d/%<y>d.png?api_key=%<key>s'
      TILE_SIZE = 256
      MAX_ZOOM = 18

      # Where the final stitched-and-cropped image for each day is written.
      # Deliberately a plain file, not a Tempfile -- a Tempfile's finalizer
      # unlinks it as soon as the Ruby object is garbage collected, which
      # happens as soon as #fetch returns and nothing holds a reference to
      # it anymore. A plain file has no such risk; it just persists until
      # the caller (or a periodic tmp cleanup) removes it -- worth clearing
      # out after generating a full multi-day book, since each day leaves
      # one file here.
      SCRATCH_DIR = Rails.root.join('tmp', 'day_map_tiles')

      # Where downloaded tiles are cached across calls, keyed by z/x/y --
      # separate from SCRATCH_DIR (which holds each day's final stitched/
      # cropped output, not the raw tiles). Persistent on purpose: unlike
      # SCRATCH_DIR's Dir.mktmpdir work_dir, this directory is never wiped
      # automatically, so tiles shared by overlapping/adjacent days only get
      # fetched from Stadia Maps once.
      TILE_CACHE_DIR = Rails.root.join('tmp', 'stadia_tile_cache')

      Result = Struct.new(:image_path, :pixel_width, :pixel_height, :mercator, :crop_origin, keyword_init: true)

      class FetchError < StandardError; end

      def initialize(lon_min:, lon_max:, lat_min:, lat_max:, target_width_px:, target_height_px:,
                     force_refresh: false, zoom: nil)
        @lon_min = lon_min
        @lon_max = lon_max
        @lat_min = lat_min
        @lat_max = lat_max
        @target_width_px = target_width_px
        @target_height_px = target_height_px
        @force_refresh = force_refresh
        @zoom = zoom
      end

      def fetch
        @cache_hits = 0
        @cache_misses = 0

        zoom = @zoom || choose_zoom
        mercator = WebMercator.new(zoom)

        # North/west corner and south/east corner of the requested box, in
        # world pixel space at this zoom (px increases east, py increases
        # south -- standard raster image row order).
        px_min, py_min = mercator.lonlat_to_pixel(@lon_min, @lat_max)
        px_max, py_max = mercator.lonlat_to_pixel(@lon_max, @lat_min)

        tile_x_min = (px_min / TILE_SIZE).floor
        tile_x_max = (px_max / TILE_SIZE).floor
        tile_y_min = (py_min / TILE_SIZE).floor
        tile_y_max = (py_max / TILE_SIZE).floor

        crop_x = (px_min - (tile_x_min * TILE_SIZE)).round
        crop_y = (py_min - (tile_y_min * TILE_SIZE)).round
        crop_w = (px_max - px_min).round
        crop_h = (py_max - py_min).round

        tile_count = (tile_x_max - tile_x_min + 1) * (tile_y_max - tile_y_min + 1)
        Rails.logger.info(
          "[TileMosaicFetcher] fetching #{tile_count} tiles at zoom #{zoom}#{@zoom ? ' (forced)' : ''} " \
          "(x #{tile_x_min}..#{tile_x_max}, y #{tile_y_min}..#{tile_y_max})" \
          "#{@force_refresh ? ' [force_refresh]' : ''}"
        )

        final_path = nil

        # Dir.mktmpdir's block form deletes the directory (and everything in
        # it -- the intermediate mosaic) once the block exits, but not
        # before: unlike Tempfile, its cleanup is scoped to this block
        # finishing, not to Ruby's GC timing.
        Dir.mktmpdir do |work_dir|
          mosaic_path = build_mosaic(work_dir, zoom, tile_x_min..tile_x_max, tile_y_min..tile_y_max)

          cropped = MiniMagick::Image.open(mosaic_path)
          cropped.crop("#{crop_w}x#{crop_h}+#{crop_x}+#{crop_y}")

          FileUtils.mkdir_p(SCRATCH_DIR)
          final_path = SCRATCH_DIR.join("#{SecureRandom.hex(8)}.png").to_s
          cropped.write(final_path)
        end

        Rails.logger.info("[TileMosaicFetcher] done: #{@cache_hits} cached, #{@cache_misses} downloaded -> #{final_path}")

        Result.new(
          image_path: final_path, pixel_width: crop_w, pixel_height: crop_h,
          mercator: mercator, crop_origin: [px_min, py_min]
        )
      end

      private

      # Smallest (least tiles, lowest resolution) zoom whose pixel coverage
      # of the bbox still meets the requested target size -- guarantees
      # enough resolution for print without fetching more tiles than needed.
      def choose_zoom
        (0..MAX_ZOOM).find do |z|
          mercator = WebMercator.new(z)
          x1, y1 = mercator.lonlat_to_pixel(@lon_min, @lat_max)
          x2, y2 = mercator.lonlat_to_pixel(@lon_max, @lat_min)
          (x2 - x1) >= @target_width_px && (y2 - y1) >= @target_height_px
        end || MAX_ZOOM
      end

      def build_mosaic(work_dir, zoom, x_range, y_range)
        canvas_w = x_range.size * TILE_SIZE
        canvas_h = y_range.size * TILE_SIZE
        mosaic_path = File.join(work_dir, 'mosaic.png')

        # Built with plain `convert` compositing rather than `montage`:
        # montage has an undocumented default behavior of labeling each tile
        # with its filename (built for contact-sheet use), which requires
        # font rendering and fails outright if no usable font is configured.
        MiniMagick::Tool::Convert.new do |c|
          c.size("#{canvas_w}x#{canvas_h}")
          c << 'xc:none'

          y_range.each_with_index do |ty, row|
            x_range.each_with_index do |tx, col|
              tile_path = download_tile(zoom, tx, ty)
              c << tile_path
              c.geometry("+#{col * TILE_SIZE}+#{row * TILE_SIZE}")
              c.composite
            end
          end

          c << mosaic_path
        end

        mosaic_path
      end

      def download_tile(zoom, x, y)
        path = tile_cache_path(zoom, x, y)

        if path.exist? && !@force_refresh
          @cache_hits += 1
          Rails.logger.debug("[TileMosaicFetcher] cache hit #{zoom}/#{x}/#{y}")
          return path.to_s
        end

        @cache_misses += 1
        url = format(TILE_URL_TEMPLATE, z: zoom, x: x, y: y, key: api_key)
        Rails.logger.debug("[TileMosaicFetcher] fetching #{zoom}/#{x}/#{y}#{@force_refresh ? ' (forced)' : ''}")

        # Errors name the tile, never the URL: the URL carries the API key.
        response = request_tile(url, "#{zoom}/#{x}/#{y}")
        unless response.is_a?(Net::HTTPSuccess)
          raise FetchError, "Tile #{zoom}/#{x}/#{y} fetch failed (HTTP #{response.code})"
        end

        FileUtils.mkdir_p(path.dirname)
        File.binwrite(path, response.body)
        path.to_s
      end

      # Read when a tile is needed, not at load: production eager-loads this
      # class, and a missing key must not stop the app from booting.
      def api_key
        ENV['STADIA_MAPS_API_KEY'].presence || raise(FetchError, 'STADIA_MAPS_API_KEY is not set')
      end

      def request_tile(url, tile)
        Net::HTTP.get_response(URI(url))
      rescue IOError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => e
        raise FetchError, "Tile #{tile} fetch failed (#{e.class})"
      end

      def tile_cache_path(zoom, x, y)
        TILE_CACHE_DIR.join(zoom.to_s, x.to_s, "#{y}.png")
      end
    end
  end
end
