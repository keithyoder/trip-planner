# app/services/renderer/map/inset.rb
# frozen_string_literal: true

module Renderer
  module Map
    # When several waypoints on a page sit close enough together that
    # they'd visually collide at that page's own zoom level, they're
    # clustered and re-rendered as a small, much-more-zoomed-in mini map in
    # a free page corner -- one whose rectangle the main route doesn't pass
    # through and doesn't overlap the title box/north arrow/scale bar.
    #
    # Reuses Renderer::Map::DrawingPrimitives (the same basemap/route/
    # waypoint drawing code as the full page) so each inset looks and
    # behaves identically to the main map, just at a tighter scale and
    # smaller rectangle.
    class Inset
      include Renderer::Map::DrawingPrimitives

      # Minimal duck-typed stand-in for Prawn's own bounding box -- only
      # needs .left/.right/.top/.bottom/.width/.height, so
      # DrawingPrimitives/PageGeometry work identically whether given the
      # page's own full area or one of these.
      InsetArea = Struct.new(:left, :right, :top, :bottom) do
        def width
          right - left
        end

        def height
          top - bottom
        end
      end

      # All eyeballed defaults -- expect to retune against real rendered
      # output.
      #
      # Insets are sized off a fixed ground scale rather than a fixed box
      # size: a tight 30m cluster gets a small inset, a spread-out 1km
      # cluster gets a bigger one, both at roughly the same zoomed-in
      # legibility -- clamped to MIN/MAX so neither a trivially tiny
      # cluster nor an unusually spread one produces an absurd box.
      INSET_METERS_PER_POINT = 6.0
      INSET_MIN_SIZE = 90.0
      INSET_MAX_SIZE = 220.0
      # If no corner is clear at a cluster's ideal size, shrink both
      # dimensions by this factor and retry, down to INSET_MIN_SIZE -- a
      # smaller inset that actually fits beats a bigger one that gets
      # silently dropped.
      INSET_SHRINK_FACTOR = 0.85
      INSET_MARGIN = 10.0
      # Where POIs are packed so tight that icons would pile up at INSET_METERS_PER_POINT
      # (Machu Picchu's viewpoints, a few dozen metres apart), the box grows until the
      # closest pair is INSET_CLUSTER_PIXEL_THRESHOLD apart, but never past these. The
      # span floor drops too, so a small cluster zooms in instead of showing 400 m around.
      INSET_CROWDED_MAX_SIZE = 300.0
      INSET_CROWDED_MIN_METERS_PER_POINT = 1.0
      CROWDED_MIN_SPAN_DEG = 0.0015
      # Pairs closer than this are the same place listed twice (a station visited on the
      # way out and back), which no zoom would pull apart.
      SAME_PLACE_METERS = 5.0
      # Zoom is intentionally left to TileMosaicFetcher's own auto-
      # selection (see fetch_basemap / choose_zoom) rather than fixed --
      # a fixed zoom covers the same real-world area per tile regardless
      # of how small the inset's own bbox is, so a tightly-cropped inset
      # would get stretched from the same coarse tile data as a large one
      # and come out soft. Auto-selection picks the smallest zoom that
      # still meets the box's own target pixel resolution (shared
      # TARGET_DPI from DrawingPrimitives -- the same zoom-overshoot/
      # label-shrinking effect this was originally meant to work around
      # turns out to happen on the main map too, so there's no reason for
      # insets to target a different DPI).
      INSET_BORDER_COLOR = '333333'
      INSET_BBOX_PAD_FRACTION = 0.35
      # ~300-400m -- floor so a 2-waypoint, 20m-apart cluster still shows
      # real surrounding map, not just two dots on a blank square.
      MIN_INSET_SPAN_DEG = 0.004
      # Page points; tune against WAYPOINT_ICON_RADIUS*2 -- icons closer
      # than this visually collide at the main page's own zoom level.
      INSET_CLUSTER_PIXEL_THRESHOLD = 26.0
      INSET_MIN_CLUSTER_SIZE = 2
      # Boxes in the top corners start below this, clear of a title box or the
      # north arrow.
      TOP_RESERVED_HEIGHT = 58.0
      NORTH_ARROW_RESERVED_WIDTH = 30.0
      NORTH_ARROW_RESERVED_HEIGHT = 40.0
      SCALE_BAR_RESERVED_WIDTH_FRACTION = 0.40
      SCALE_BAR_RESERVED_HEIGHT = 20.0
      # Buffer around a candidate inset rect when checking against the
      # route line -- a literal point-in-rect test lets the route curve
      # right along the rect's edge without technically failing, which
      # still looks cramped/overlapping once drawn.
      INSET_ROUTE_CLEARANCE = 14.0
      CORNER_PRIORITY = %i[top_left bottom_right bottom_left top_right].freeze

      Plan = Struct.new(:cluster_waypoints, :corner, :rect, :bbox, keyword_init: true)

      def initialize(route, signal_stretches)
        @route = route
        @signal_stretches = signal_stretches
      end

      # Determines which waypoint clusters need an inset and where each
      # one goes -- WITHOUT fetching any basemap tiles or drawing
      # anything. Callers use this to know which waypoints to skip on the
      # main map (see #covered_waypoints) and where to draw a "this area
      # is shown in the inset" outline, before calling #draw_planned to
      # actually render the insets.
      #
      # @param main_tile_result, main_area the FULL page's own basemap/
      #   area -- used only to detect which waypoints visually collide at
      #   the main page's own zoom level.
      # @param main_route_points [Array<[Float, Float]>] the main route's
      #   line already converted to page points, used to avoid placing an
      #   inset over a corner the route actually passes through.
      # @param title_rect [Hash] where the page's title box will be drawn
      # @return [Array<Plan>]
      def plan(main_tile_result, main_area, page_waypoints, main_route_points, title_rect:)
        @title_rect = title_rect
        clusters = cluster_waypoints_for_insets(page_waypoints, main_tile_result, main_area)
                   .reject { |c| start_end_loop_closure?(c) }
        return [] if clusters.blank?

        # main_route_points comes from draw_range, which is deliberately
        # extended PAST this page's own visible bbox (see
        # MapPageGeometry.extend_range_to_bbox) so the drawn line doesn't
        # dead-end mid-page. Those off-page points would otherwise read as
        # "route nearby" for every corner near whichever edge the line
        # exits through -- filter down to only what's actually visible
        # here before using them for corner-clearance checks.
        visible_route_points = main_route_points.select do |pt|
          pt[0].between?(main_area.left, main_area.right) && pt[1].between?(main_area.bottom, main_area.top)
        end

        used_corners = []

        clusters.filter_map do |cluster_waypoints|
          width, height = inset_dimensions(cluster_waypoints)
          corner, width, height = fit_inset(main_area, visible_route_points, used_corners, width, height)
          unless corner
            Rails.logger.warn("[Renderer::Map::Inset] no free page corner for an inset even at minimum size (route #{@route.id}) -- skipping")
            next
          end

          used_corners << corner
          rect = inset_rect(main_area, corner, width, height)
          inset_area = InsetArea.new(rect[:left], rect[:right], rect[:top], rect[:bottom])
          bbox = inset_bbox(cluster_waypoints, inset_area)

          Plan.new(cluster_waypoints: cluster_waypoints, corner: corner, rect: rect, bbox: bbox)
        end
      end

      # Tries the cluster's own ideal size first; if no corner is clear at
      # that size, shrinks both dimensions by INSET_SHRINK_FACTOR and
      # retries (checking every corner again each step), down to
      # INSET_MIN_SIZE. Returns [nil, width, height] if even the minimum
      # size can't find a clear corner.
      def fit_inset(area, route_points, used_corners, width, height)
        size_w = width
        size_h = height

        loop do
          corner = choose_inset_corner(area, route_points, used_corners, size_w, size_h)
          return [corner, size_w, size_h] if corner
          break if size_w <= INSET_MIN_SIZE && size_h <= INSET_MIN_SIZE

          size_w = [size_w * INSET_SHRINK_FACTOR, INSET_MIN_SIZE].max
          size_h = [size_h * INSET_SHRINK_FACTOR, INSET_MIN_SIZE].max
        end

        [nil, size_w, size_h]
      end

      # Every waypoint that will actually be drawn inside ANY planned
      # inset -- broader than just each entry's own cluster_waypoints,
      # since #draw_planned also shows anything else that happens to fall
      # inside an inset's own padded bbox (see #draw_inset). Callers
      # should exclude this full set from the main map, not just the
      # clusters that triggered each inset, or a waypoint could end up
      # drawn on both.
      def covered_waypoints(plan, all_page_waypoints)
        plan.flat_map do |entry|
          all_page_waypoints.select do |wp|
            Renderer::Map::PageGeometry.within_bbox?(wp, entry.bbox)
          end
        end.uniq
      end

      # Actually renders each planned inset: a tightly-zoomed mini
      # basemap + route + waypoints in its own reserved corner rectangle,
      # with a border.
      def draw_planned(pdf, plan, all_page_waypoints, all_coordinates)
        plan.each { |entry| draw_inset(pdf, entry, all_page_waypoints, all_coordinates) }
      end

      private

      # True only when a cluster is EXACTLY the route's own start and end
      # waypoint -- a city-tour day that loops back to the same hotel it
      # departed from. That's one meaningful location, not several
      # distinct POIs crowded together, so a zoomed inset for it adds
      # nothing. Deliberately narrow: a cluster with other nearby stops
      # alongside the start/end point (size > 2) still gets its inset as
      # normal.
      def start_end_loop_closure?(cluster_waypoints)
        return false unless cluster_waypoints.size == 2

        loop_ids = [@route.waypoint_start&.id, @route.waypoint_end&.id].compact.sort
        cluster_waypoints.map(&:id).sort == loop_ids
      end

      # Groups waypoints that would visually crowd together at THIS page's
      # own zoom level -- any two whose PAGE-SPACE distance is under
      # INSET_CLUSTER_PIXEL_THRESHOLD count as crowded, since legibility
      # depends on how zoomed in this particular page already is, not on
      # real-world distance. Grows each cluster transitively (if C is close
      # to B and B is close to A, all three group together even if A and C
      # alone aren't within the threshold of each other).
      def cluster_waypoints_for_insets(waypoints, tile_result, area)
        return [] if waypoints.size < INSET_MIN_CLUSTER_SIZE

        points = waypoints.map do |wp|
          Renderer::Map::PageGeometry.to_page_point(tile_result, area, wp.lonlat.x, wp.lonlat.y)
        end
        assigned = Array.new(waypoints.size, false)
        clusters = []

        waypoints.each_index do |i|
          next if assigned[i]

          indices = [i]
          assigned[i] = true
          queue = [i]

          until queue.empty?
            current = queue.shift
            waypoints.each_index do |j|
              next if assigned[j]

              dist = Math.hypot(points[current][0] - points[j][0], points[current][1] - points[j][1])
              next if dist > INSET_CLUSTER_PIXEL_THRESHOLD

              assigned[j] = true
              indices << j
              queue << j
            end
          end

          clusters << indices.map { |idx| waypoints[idx] } if indices.size >= INSET_MIN_CLUSTER_SIZE
        end

        clusters
      end

      # Picks the first candidate corner (in CORNER_PRIORITY order) whose
      # would-be inset rectangle doesn't overlap the title box, north
      # arrow, or scale bar, and has no main route point within
      # INSET_ROUTE_CLEARANCE of it -- i.e. a corner the route genuinely
      # doesn't pass through OR hug the edge of on this page.
      def choose_inset_corner(area, main_route_points, used_corners, width, height)
        reserved_rects = [@title_rect, north_arrow_reserved_rect(area), scale_bar_reserved_rect(area)]

        (CORNER_PRIORITY - used_corners).find do |corner|
          rect = inset_rect(area, corner, width, height)
          clearance_rect = expand_rect(rect, INSET_ROUTE_CLEARANCE)
          reserved_rects.none? { |r| rects_overlap?(rect, r) } &&
            main_route_points.none? { |pt| point_in_rect?(pt, clearance_rect) }
        end
      end

      def expand_rect(rect, margin)
        { left: rect[:left] - margin, right: rect[:right] + margin,
          bottom: rect[:bottom] - margin, top: rect[:top] + margin }
      end

      # Target box size (PDF points) for a cluster, derived from its own
      # padded real-world span at INSET_METERS_PER_POINT -- NOT forced
      # square, so an elongated cluster (e.g. waypoints strung along a
      # street) gets a proportionally elongated inset rather than wasted
      # blank margin on its short axis.
      def inset_dimensions(cluster_waypoints)
        _center_lon, center_lat, lon_span_deg, lat_span_deg = padded_center_and_span(cluster_waypoints)

        km_per_deg_lon = Renderer::Map::PageGeometry::KM_PER_DEG_LAT * Math.cos(center_lat * Math::PI / 180)
        lon_span_m = lon_span_deg * km_per_deg_lon * 1000.0
        lat_span_m = lat_span_deg * Renderer::Map::PageGeometry::KM_PER_DEG_LAT * 1000.0

        meters_per_point = meters_per_point_for(cluster_waypoints)
        max_size = meters_per_point < INSET_METERS_PER_POINT ? INSET_CROWDED_MAX_SIZE : INSET_MAX_SIZE
        width = (lon_span_m / meters_per_point).clamp(INSET_MIN_SIZE, max_size)
        height = (lat_span_m / meters_per_point).clamp(INSET_MIN_SIZE, max_size)

        [width, height]
      end

      # The ground scale for a cluster: the normal one, or finer when its closest pair of
      # places would otherwise sit closer together than their icons are wide.
      def meters_per_point_for(cluster_waypoints)
        closest = closest_pair_meters(cluster_waypoints)
        return INSET_METERS_PER_POINT unless closest

        (closest / INSET_CLUSTER_PIXEL_THRESHOLD)
          .clamp(INSET_CROWDED_MIN_METERS_PER_POINT, INSET_METERS_PER_POINT)
      end

      def crowded?(cluster_waypoints)
        meters_per_point_for(cluster_waypoints) < INSET_METERS_PER_POINT
      end

      # Metres between the two closest distinct places, or nil if there aren't two.
      def closest_pair_meters(cluster_waypoints)
        km_per_deg = Renderer::Map::PageGeometry::KM_PER_DEG_LAT * 1000.0
        cos_lat = Math.cos(cluster_waypoints.first.lonlat.y * Math::PI / 180)
        distances = cluster_waypoints.combination(2).map do |first, second|
          Math.hypot((first.lonlat.x - second.lonlat.x) * cos_lat, first.lonlat.y - second.lonlat.y) * km_per_deg
        end
        distances.reject { |meters| meters < SAME_PLACE_METERS }.min
      end

      def north_arrow_reserved_rect(area)
        { left: area.right - NORTH_ARROW_RESERVED_WIDTH, right: area.right,
          bottom: area.top - NORTH_ARROW_RESERVED_HEIGHT, top: area.top }
      end

      # bar_points (the scale bar's actual drawn width) isn't known yet at
      # corner-selection time -- draw_scale_bar runs later and depends on
      # the page's own bbox math. This reserves a generously wide fixed
      # fraction of the page instead, since an inset only needs to roughly
      # avoid the corner, not hug it exactly.
      def scale_bar_reserved_rect(area)
        { left: area.left, right: area.left + (area.width * SCALE_BAR_RESERVED_WIDTH_FRACTION),
          bottom: area.bottom, top: area.bottom + SCALE_BAR_RESERVED_HEIGHT }
      end

      def inset_rect(area, corner, width, height)
        left, right = if corner.to_s.end_with?('right')
                        [area.right - width - INSET_MARGIN, area.right - INSET_MARGIN]
                      else
                        [area.left + INSET_MARGIN, area.left + INSET_MARGIN + width]
                      end

        if corner.to_s.start_with?('top')
          top = area.top - TOP_RESERVED_HEIGHT - INSET_MARGIN
          bottom = top - height
        else
          bottom = area.bottom + INSET_MARGIN
          top = bottom + height
        end

        { left: left, right: right, bottom: bottom, top: top }
      end

      def rects_overlap?(a, b)
        a[:left] < b[:right] && a[:right] > b[:left] && a[:bottom] < b[:top] && a[:top] > b[:bottom]
      end

      def point_in_rect?(point, rect)
        x, y = point
        x.between?(rect[:left], rect[:right]) && y.between?(rect[:bottom], rect[:top])
      end

      # Renders one already-planned inset: fetches a fresh, much closer
      # basemap crop around the plan's own bbox, then reuses the exact
      # same drawing pipeline as the full page, just scoped to this small
      # InsetArea.
      def draw_inset(pdf, entry, all_page_waypoints, all_coordinates)
        rect = entry.rect
        bbox = entry.bbox
        inset_area = InsetArea.new(rect[:left], rect[:right], rect[:top], rect[:bottom])

        tile_result = fetch_basemap(bbox, inset_area)

        # Widened past just the originally-clustered waypoints -- anything
        # else that happens to fall inside the padded inset view gets shown
        # too, for a more useful, less arbitrarily-cropped mini map. (Also
        # exactly what #covered_waypoints uses to decide what the main map
        # should skip -- keep these in sync.)
        inset_waypoints = all_page_waypoints.select { |wp| Renderer::Map::PageGeometry.within_bbox?(wp, bbox) }
        inset_range = coordinate_range_in_bbox(all_coordinates, bbox)

        pdf.fill_color('FFFFFF')
        pdf.fill_rectangle([inset_area.left, inset_area.top], inset_area.width, inset_area.height)
        pdf.fill_color('000000')

        draw_basemap_image(pdf, tile_result, inset_area)
        if inset_range
          clip_to(pdf, inset_area) { draw_inset_route(pdf, all_coordinates, inset_range, tile_result, inset_area) }
        end
        draw_basemap_labels(pdf, tile_result, inset_area)

        inset_route_points = if inset_range
                               all_coordinates[inset_range].map do |lon, lat, *|
                                 Renderer::Map::PageGeometry.to_page_point(tile_result, inset_area, lon, lat)
                               end
                             else
                               []
                             end
        draw_waypoints(pdf, inset_waypoints, tile_result, inset_area, route_points: inset_route_points)

        pdf.stroke_color(INSET_BORDER_COLOR)
        pdf.line_width(1.5)
        pdf.stroke_rectangle([inset_area.left, inset_area.top], inset_area.width, inset_area.height)
        pdf.stroke_color('000000')
        pdf.line_width(1)
      end

      # Tight geographic bbox around a cluster's own waypoints, padded
      # generously and aspect-matched to the (now variably-sized) inset
      # rectangle -- match_aspect_ratio may still nudge one dimension
      # slightly wider than padded_center_and_span alone would give, since
      # inset_dimensions clamps width/height independently and that can
      # shift the box's aspect ratio away from the cluster's own.
      def inset_bbox(cluster_waypoints, inset_area)
        center_lon, center_lat, lon_span, lat_span = padded_center_and_span(cluster_waypoints)

        Renderer::Map::PageGeometry.match_aspect_ratio(
          center_lon - (lon_span / 2.0), center_lon + (lon_span / 2.0),
          center_lat - (lat_span / 2.0), center_lat + (lat_span / 2.0),
          inset_area
        )
      end

      # Cluster center + padded lon/lat span in degrees -- shared by both
      # inset_dimensions (to size the box) and inset_bbox (to fetch the
      # matching basemap crop), so the two stay derived from identical
      # numbers. A floor (MIN_INSET_SPAN_DEG) keeps a very tight cluster
      # from zooming in absurdly close.
      def padded_center_and_span(cluster_waypoints)
        lons = cluster_waypoints.map { |wp| wp.lonlat.x }
        lats = cluster_waypoints.map { |wp| wp.lonlat.y }
        lon_min, lon_max = lons.minmax
        lat_min, lat_max = lats.minmax

        floor = crowded?(cluster_waypoints) ? CROWDED_MIN_SPAN_DEG : MIN_INSET_SPAN_DEG
        lon_span = [lon_max - lon_min, floor].max * (1 + (2 * INSET_BBOX_PAD_FRACTION))
        lat_span = [lat_max - lat_min, floor].max * (1 + (2 * INSET_BBOX_PAD_FRACTION))
        center_lon = (lon_min + lon_max) / 2.0
        center_lat = (lat_min + lat_max) / 2.0

        [center_lon, center_lat, lon_span, lat_span]
      end

      # Index range (into the FULL route geometry) of every coordinate
      # falling inside the inset's bbox -- min..max of matches, so the
      # inset's route line is drawn by the same code as the main page's.
      def coordinate_range_in_bbox(all_coordinates, bbox)
        matching = all_coordinates.each_index.select do |i|
          Renderer::Map::PageGeometry.within_bbox_coords?(all_coordinates[i], bbox)
        end
        return nil if matching.empty?

        matching.min..matching.max
      end
    end
  end
end
