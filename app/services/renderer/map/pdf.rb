# app/services/renderer/map/pdf.rb
# frozen_string_literal: true

module Renderer
  module Map
    # Renders a single day's route as a full-page atlas-style map: a real,
    # professionally-styled Stadia Maps tile basemap (same "outdoors" style
    # already used by the web app's Leaflet map -- see map_manager.js) with
    # a vector overlay of the trip's own route, waypoint markers, a coverage
    # wash, corner insets for crowded waypoint clusters, a scale bar, and a
    # north arrow.
    #
    # This class itself is now just the page lifecycle -- picking
    # orientation, splitting long days across multiple pages, and
    # sequencing the draw. The actual drawing work is split across:
    #
    #   - Renderer::Map::PageGeometry     -- pure bbox/aspect/split math
    #   - Renderer::Map::DrawingPrimitives -- basemap/route/waypoint
    #                                          drawing, shared with
    #                                          Renderer::Map::Inset
    #   - Renderer::Map::CoverageOverlay  -- the cellular coverage wash
    #   - Renderer::Map::Inset            -- corner insets for crowded
    #                                          waypoint clusters
    #   - Renderer::Map::Decorations      -- title band, scale bar, north
    #                                          arrow
    #
    # This intentionally does NOT hand-roll road/border styling -- the tile
    # basemap already has real cartographic work behind it (road hierarchy,
    # terrain shading, place labels).
    #
    # Projection: standard XYZ map tiles use Web Mercator, not simple
    # equirectangular -- see Renderer::Map::TileMosaicFetcher / Renderer::
    # Map::WebMercator. The vector overlay uses the exact same Web Mercator
    # pixel math as the fetched basemap image so the two stay precisely
    # aligned regardless of latitude.
    #
    # Aspect ratio: a day's bounding box is rarely the same shape as the
    # page. Since Prawn's `image` stretches a raster to fill whatever
    # width/height you give it, an unmatched aspect ratio would visibly warp
    # the basemap -- so the geographic box is padded to match the page's
    # aspect ratio *before* fetching tiles.
    #
    # Orientation: each page's own landscape/portrait orientation is chosen
    # automatically from that page's route shape -- since this renderer
    # picks a page's shape before it exists, #draw owns ALL of its own page
    # creation. Callers must NOT call pdf.start_new_page before invoking
    # #draw -- #draw always starts at least one fresh page itself, and
    # possibly more for a multi-page day.
    #
    # == Usage
    #
    #   # standalone, for testing one day:
    #   Renderer::Map::Pdf.new(route).render_to_pdf.render_file('/tmp/day_map.pdf')
    #
    #   # composing into a larger book -- no pdf.start_new_page needed here,
    #   # #draw handles it:
    #   Renderer::Map::Pdf.new(route).draw(pdf)
    #
    class Pdf
      include Renderer::Map::DrawingPrimitives
      include Renderer::Map::Decorations

      BBOX_PAD_FRACTION = 0.10
      INSET_COVERAGE_BOX_COLOR = '333333'

      # Maximum geographic width/height a single page's map may cover. Real
      # printed atlases cap the area per page rather than shrinking a long
      # day to an illegibly tiny scale -- once the route would need to span
      # more than this in either dimension, it's split across multiple
      # pages instead. Purely a style choice; tune freely (or override via
      # the max_span_km: keyword).
      #
      # Pass AUTO to disable splitting entirely and always render a day as
      # one single page/map, however far it spans.
      AUTO = Float::INFINITY
      MAX_SPAN_KM = AUTO

      FONT_DIR = Rails.root.join('app', 'assets', 'fonts')

      def initialize(route, locale: I18n.locale.to_s, max_span_km: MAX_SPAN_KM)
        @route = route
        @locale = locale
        @max_span_km = max_span_km
        @coverage_overlay = Renderer::Map::CoverageOverlay.new(route)
        @inset_renderer = Renderer::Map::Inset.new(route)
      end

      # @return [Prawn::Document] a standalone PDF (one or more pages), for
      #   quick testing
      def render_to_pdf(page_size: 'A4', margin: 36)
        # skip_page_creation: true -- draw() always starts its own first
        # page (with whatever orientation best fits it), so letting
        # Prawn::Document.new auto-create an initial page here would leave a
        # blank, wrongly-oriented page 1 in the output.
        pdf = Prawn::Document.new(page_size: page_size, margin: margin, skip_page_creation: true)
        draw(pdf, page_size: page_size)
        pdf
      end

      # Draws the map, starting and orienting all of its own page(s) on the
      # given Prawn::Document. A single call may add MORE than one page: if
      # the day's route spans more than max_span_km in either dimension,
      # it's split across multiple consecutive map pages, each independently
      # oriented and at its own tight, legible scale.
      def draw(pdf, page_size: 'LETTER')
        coordinates = safe_coordinates
        if coordinates.blank?
          pdf.start_new_page(layout: :portrait, size: page_size)
          setup_fonts(pdf)
          draw_placeholder(pdf, 'No route geometry available')
          return
        end

        waypoints = @route.waypoints.to_a.reject(&:routing?)
        ranges = Renderer::Map::PageGeometry.split_into_segments(coordinates, @max_span_km)

        ranges.each_with_index do |range, index|
          segment_coords = coordinates[range]
          orientation = Renderer::Map::PageGeometry.choose_orientation(segment_coords)
          pdf.start_new_page(layout: orientation, size: page_size)
          setup_fonts(pdf)
          draw_page(pdf, coordinates, range, waypoints, index + 1, ranges.size)
        end
      end

      private

      def draw_page(pdf, all_coordinates, range, all_waypoints, part_number, total_parts)
        area = pdf.bounds
        segment_coords = all_coordinates[range]

        # Two-pass bbox: first from the route alone, to decide which
        # waypoints are actually "in play" for this page; then recomputed
        # including those, so the page widens slightly if a relevant
        # waypoint (e.g. a POI set back from the road) sits just outside
        # the raw route line's own bounds.
        route_only_bbox = Renderer::Map::PageGeometry.compute_bbox(segment_coords, [], area,
                                                                   pad_fraction: BBOX_PAD_FRACTION)
        segment_waypoints = all_waypoints.select { |wp| Renderer::Map::PageGeometry.within_bbox?(wp, route_only_bbox) }
        bbox = Renderer::Map::PageGeometry.compute_bbox(segment_coords, segment_waypoints, area,
                                                        pad_fraction: BBOX_PAD_FRACTION)

        tile_result = fetch_basemap(bbox, area)

        # For DRAWING the line, extend past this page's own tight segment
        # boundary -- along the full route, in both directions -- until
        # we're actually outside the visible (padded) map area. Overlap
        # with the neighboring page is expected and fine.
        draw_range = Renderer::Map::PageGeometry.extend_range_to_bbox(all_coordinates, range, bbox)

        draw_basemap_image(pdf, tile_result, area)
        @coverage_overlay.draw(pdf, tile_result, area, bbox)
        draw_route(pdf, all_coordinates, draw_range, tile_result, area)

        main_route_points = all_coordinates[draw_range].map do |lon, lat, *|
          Renderer::Map::PageGeometry.to_page_point(tile_result, area, lon, lat)
        end

        inset_plan = @inset_renderer.plan(tile_result, area, segment_waypoints, main_route_points)
        covered = @inset_renderer.covered_waypoints(inset_plan, segment_waypoints)
        main_display_waypoints = segment_waypoints - covered

        draw_waypoints(pdf, main_display_waypoints, tile_result, area, route_points: main_route_points)
        draw_inset_coverage_boxes(pdf, inset_plan, tile_result, area)
        @inset_renderer.draw_planned(pdf, inset_plan, segment_waypoints, all_coordinates)

        draw_title_band(pdf, area, part_number, total_parts)
        draw_scale_bar(pdf, bbox, area)
        draw_north_arrow(pdf, area)
      end

      def safe_coordinates
        @route.geom&.coordinates
      rescue RGeo::Error::InvalidGeometry
        Rails.logger.warn("[Renderer::Map::Pdf] route #{@route.id} has invalid geometry")
        nil
      end

      # A thin outline on the main map showing exactly what geographic
      # area each planned inset covers -- since those waypoints no longer
      # get their own icons drawn here (see #draw_page), this is what
      # tells the reader "look in the corner for what's in this box."
      # bbox is lon/lat axis-aligned, and Web Mercator preserves that
      # (x depends only on lon, y only on lat), so just the two opposite
      # corners are enough to get an axis-aligned rectangle in page space
      # too -- no need to project all four corners.
      def draw_inset_coverage_boxes(pdf, inset_plan, tile_result, area)
        inset_plan.each do |entry|
          top_left = Renderer::Map::PageGeometry.to_page_point(tile_result, area, entry.bbox[:lon_min],
                                                               entry.bbox[:lat_max])
          bottom_right = Renderer::Map::PageGeometry.to_page_point(tile_result, area, entry.bbox[:lon_max],
                                                                   entry.bbox[:lat_min])

          pdf.stroke_color(INSET_COVERAGE_BOX_COLOR)
          pdf.line_width(0.5)
          pdf.stroke_rectangle(top_left, bottom_right[0] - top_left[0], top_left[1] - bottom_right[1])
        end

        pdf.stroke_color('000000')
        pdf.line_width(1)
      end

      # Prawn's built-in base-14 fonts (Helvetica, etc.) only support the old
      # Windows-1252 character set -- real place names, translated narrative
      # text, and even plain punctuation like en/em-dashes or curly quotes
      # can fall outside that range. Registering a real Unicode TTF font
      # once, up front, avoids hitting this again on every new string.
      def setup_fonts(pdf)
        pdf.font_families.update(
          'DejaVuSans' => {
            normal: FONT_DIR.join('DejaVuSans.ttf').to_s,
            bold: FONT_DIR.join('DejaVuSans-Bold.ttf').to_s
          },
          ICON_FONT => {
            normal: FONT_DIR.join('bootstrap-icons.ttf').to_s
          }
        )
        pdf.font('DejaVuSans')
      end

      def draw_placeholder(pdf, message)
        pdf.font_size(12) do
          pdf.text_box(message, at: [pdf.bounds.left, pdf.bounds.top / 2], align: :center,
                                width: pdf.bounds.width)
        end
      end
    end
  end
end
