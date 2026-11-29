# frozen_string_literal: true

module Renderer
  module Map
    # The part of the world the map server needs data for: everything any
    # route's map page shows. Far smaller than one rectangle around the trip.
    class DownloadArea
      # Extra on every side, in degrees (about 25 km), so that changes to a route
      # rarely reach outside what was downloaded. Costs about a seventh more data.
      MARGIN_DEG = 0.25

      Result = Struct.new(:geojson, :square_km, keyword_init: true)

      # Separates routes with a line to draw from those saved with a broken one,
      # such as a single point, which can't even be read.
      #
      # @return [Array(Array, Array)] usable routes, broken routes
      def self.partition_readable(routes)
        routes.to_a.partition do |route|
          route.geom.present?
        rescue RGeo::Error::InvalidGeometry
          false
        end
      end

      def initialize(routes)
        @routes = routes
      end

      # @return [Result] a GeoJSON Polygon or MultiPolygon, and its size
      # @raise [RuntimeError] if no route has a line
      def call
        boxes = @routes.filter_map { |route| envelope(route, MARGIN_DEG) }
        raise 'No route has a line to take a map area from' if boxes.empty?

        geojson, square_meters = ActiveRecord::Base.connection.select_rows(union_query(boxes)).first

        Result.new(geojson: geojson, square_km: (square_meters.to_f / 1_000_000).round)
      end

      # Which routes need map data beyond an area downloaded earlier. While there
      # are none, that area is still good, whatever else about the routes changed.
      #
      # @param geojson [String] an area as returned by #call
      # @return [Array] the routes whose map page reaches outside it
      def outside(geojson)
        # Without the margin: that is the slack being used up.
        pages = @routes.filter_map { |route| (box = envelope(route, 0)) && [route, box] }
        return [] if pages.empty?

        numbers = ActiveRecord::Base.connection.select_values(outside_query(geojson, pages.map(&:last)))
        numbers.map { |number| pages.fetch(number - 1).first }
      end

      private

      # The boxes go in as one JSON value, so no number is pasted into the SQL.
      def union_query(boxes)
        ActiveRecord::Base.sanitize_sql([<<~SQL.squish, { boxes: boxes.to_json }])
          SELECT ST_AsGeoJSON(area, 5), ST_Area(area::geography)
          FROM (
            SELECT ST_Union(ST_MakeEnvelope((box->>0)::float, (box->>1)::float,
                                            (box->>2)::float, (box->>3)::float, 4326)) AS area
            FROM json_array_elements(CAST(:boxes AS json)) AS box
          ) AS merged
        SQL
      end

      # @return [String] SQL giving the positions, from 1, of the boxes that are not
      #   wholly inside the area
      def outside_query(geojson, boxes)
        ActiveRecord::Base.sanitize_sql([<<~SQL.squish, { area: geojson, boxes: boxes.to_json }])
          SELECT position
          FROM json_array_elements(CAST(:boxes AS json)) WITH ORDINALITY AS list(box, position)
          WHERE NOT ST_Covers(
            ST_SetSRID(ST_GeomFromGeoJSON(:area), 4326),
            ST_MakeEnvelope((box->>0)::float, (box->>1)::float, (box->>2)::float, (box->>3)::float, 4326)
          )
          ORDER BY position
        SQL
      end

      # @return [Array(Float, Float, Float, Float), nil] west, south, east, north
      def envelope(route, margin)
        coordinates = route.geom&.coordinates
        return nil if coordinates.blank?

        stops = route.waypoints.to_a.reject(&:routing?)
        box, = Renderer::Map::PageGeometry.page_bbox(coordinates, stops, page_for(coordinates))
        [box[:lon_min] - margin, box[:lat_min] - margin, box[:lon_max] + margin, box[:lat_max] + margin]
      end

      # The map's drawing area on the day plan's paper, turned the way the page
      # will be.
      def page_for(coordinates)
        short, long = PDF::Core::PageGeometry::SIZES.fetch(Renderer::DayPlanPdf::PAGE_SIZE)
                                                    .map { |side| side - (2.0 * Renderer::DayPlanPdf::MARGIN) }
        landscape = Renderer::Map::PageGeometry.choose_orientation(coordinates) == :landscape

        Page.new(*(landscape ? [long, short] : [short, long]))
      end

      Page = Struct.new(:width, :height)
    end
  end
end
