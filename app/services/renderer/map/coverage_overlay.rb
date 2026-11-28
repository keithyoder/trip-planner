# app/services/renderer/map/coverage_overlay.rb
# frozen_string_literal: true

module Renderer
  module Map
    # Very light translucent wash showing the buffered cellular coverage
    # corridor (see NetworkCoverage::RouteCoverageBuilder/Union) for a
    # route, clipped per-draw to whatever bbox is currently visible.
    # Self-contained: fetches and normalizes its own geometry once in
    # #initialize, independent of Pdf/Inset's own state.
    class CoverageOverlay
      COVERAGE_COLOR = '9C27B0'
      COVERAGE_OPACITY = 0.20

      def initialize(route)
        @geometry = normalize_geometry(fetch_geometry(route))
      end

      # Drawn UNDER the route line and waypoints (caller's responsibility to
      # sequence it that way) so those stay crisp -- this is background
      # context, not a foreground data layer.
      def draw(pdf, tile_result, area, bbox)
        return unless @geometry

        pdf.transparent(COVERAGE_OPACITY) do
          each_exterior_ring(@geometry) do |ring|
            next unless ring_overlaps_bbox?(ring, bbox)

            points = ring.map { |lon, lat| Renderer::Map::PageGeometry.to_page_point(tile_result, area, lon, lat) }
            next if points.size < 3

            pdf.fill_color(COVERAGE_COLOR)
            pdf.fill_polygon(*points)
          end
        end

        pdf.fill_color('000000')
      end

      private

      # Only coverage already fetched (see lib/tasks/coverage.rake), like the
      # route page's map: drawing a PDF must not wait on a carrier's server.
      # Countries not fetched yet are simply left unshaded.
      def fetch_geometry(route)
        NetworkCoverage::RouteCoverageBuilder.new(fetch_if_missing: false).build_for_route(route)
      end

      # The fetched geometry may be a single RGeo geometry, an Array of them
      # (one per country a route crosses -- see
      # RouteCoverageBuilder#build_for_route), or a raw GeoJSON Hash.
      # Normalize once up front so #draw doesn't need to care which shape it
      # got.
      def normalize_geometry(geometry)
        return nil if geometry.nil?

        case geometry
        when Array
          geometry.map { |g| normalize_geometry(g) }.compact.presence
        when Hash
          geometry.deep_symbolize_keys
        else
          geometry # RGeo geometry object
        end
      end

      def each_exterior_ring(geometry, &block)
        case geometry
        when Array
          geometry.each { |g| each_exterior_ring(g, &block) }
        when Hash
          each_geojson_exterior_ring(geometry, &block)
        else
          each_rgeo_exterior_ring(geometry, &block)
        end
      end

      def each_geojson_exterior_ring(geometry, &block)
        case geometry[:type]
        when 'Polygon'
          yield geometry[:coordinates].first
        when 'MultiPolygon'
          geometry[:coordinates].each { |polygon_coords| yield polygon_coords.first }
        when 'GeometryCollection'
          geometry[:geometries].each { |g| each_geojson_exterior_ring(g, &block) }
        end
      end

      # Interior rings (holes) are intentionally dropped -- a buffered route
      # corridor practically never has meaningful holes, and Prawn's
      # fill_polygon has no even-odd fill support to render them properly
      # anyway.
      def each_rgeo_exterior_ring(geometry, &block)
        case geometry
        when RGeo::Feature::Polygon
          yield geometry.exterior_ring.points.map { |pt| [pt.x, pt.y] }
        when RGeo::Feature::MultiPolygon, RGeo::Feature::GeometryCollection
          geometry.each { |g| each_rgeo_exterior_ring(g, &block) }
        end
      end

      def ring_overlaps_bbox?(ring, bbox)
        lons = ring.map { |c| c[0] }
        lats = ring.map { |c| c[1] }
        lons.max >= bbox[:lon_min] && lons.min <= bbox[:lon_max] &&
          lats.max >= bbox[:lat_min] && lats.min <= bbox[:lat_max]
      end
    end
  end
end
