# app/services/renderer/map/drawing_primitives.rb
# frozen_string_literal: true

module Renderer
  module Map
    # Shared "draw stuff onto a pdf/tile_result/area" toolkit used by both
    # Renderer::Map::Pdf (the full page) and Renderer::Map::Inset (each
    # small corner map) -- pulled out specifically so an inset can render
    # an identical basemap/route/waypoint stack at a different
    # scale/position without duplicating any of this logic.
    #
    # Includers must define @route (used by surface_segments) and
    # @signal_stretches (see NetworkCoverage::RouteSignal).
    module DrawingPrimitives
      include Renderer::WaypointIconography

      RouteStyle = Struct.new(:band_width, :line_width, :band_in_insets, keyword_init: true)
      ROUTE_STYLES = {
        # For Stadia's pale map. Insets get the thin line only, so their
        # streets stay clear.
        faint: RouteStyle.new(band_width: 2.5, line_width: 0.8, band_in_insets: false),
        # For our atlas map, where the route would get lost among red and
        # orange roads.
        highlighter: RouteStyle.new(band_width: 8.0, line_width: 1.4, band_in_insets: true)
      }.freeze
      # The route band says whether there is mobile signal on that stretch of
      # road. Pink stands apart from the atlas map's red and orange roads, and is
      # kept light so that a long gap doesn't dominate the page.
      SignalPaint = Struct.new(:color, :opacity)
      SIGNAL_PAINTS = {
        signal: SignalPaint.new('1FA64A', 0.45),
        no_signal: SignalPaint.new('E0388C', 0.40),
        no_data: SignalPaint.new('777777', 0.55)
      }.freeze
      ROUTE_LINE_OPACITY = 0.85
      WAYPOINT_ICON_RADIUS = 6.0
      WAYPOINT_ICON_SIZE = 7
      TARGET_DPI = 250
      # How far a waypoint's badge is pushed off the route line, and how
      # widely the two leader lines fan out from the badge before
      # converging back on the waypoint's true location.
      WAYPOINT_OFFSET_DISTANCE = 16.0
      LEADER_SPREAD_DEG = 20.0
      LEADER_TARGET_DOT_RADIUS = 1.2
      # How close a badge's own circle is allowed to sit next to a
      # DIFFERENT stretch of route (not the one it's leaning away from) --
      # a bit past the icon radius so it's a real gap, not just
      # edge-touching.
      BADGE_ROUTE_CLEARANCE = WAYPOINT_ICON_RADIUS + 3.0
      # If neither straight perpendicular direction is clear (a dense
      # little road network, common in a tightly-zoomed inset), sweep
      # outward in this step around the compass looking for one that is,
      # widening the offset distance and re-sweeping up to this many times
      # before giving up and accepting the least-bad option.
      WAYPOINT_OFFSET_ANGLE_STEP_DEG = 30
      WAYPOINT_OFFSET_MAX_ATTEMPTS = 3

      # Our own map server when MAP_SERVER_URL is set, otherwise Stadia tiles.
      # Raises TileMosaicFetcher::FetchError either way: a day plan without its
      # basemap must not look like a finished one.
      def fetch_basemap(bbox, area, zoom: nil)
        server = ENV['MAP_SERVER_URL'].presence
        if server
          return Renderer::Map::TileServerFetcher.new(base_url: server, width_pt: area.width,
                                                      height_pt: area.height, **bbox).fetch
        end

        target_width_px = (area.width / 72.0 * TARGET_DPI).round
        target_height_px = (area.height / 72.0 * TARGET_DPI).round

        Renderer::Map::TileMosaicFetcher.new(
          lon_min: bbox[:lon_min], lon_max: bbox[:lon_max],
          lat_min: bbox[:lat_min], lat_max: bbox[:lat_max],
          target_width_px: target_width_px, target_height_px: target_height_px,
          zoom: zoom
        ).fetch
      end

      def draw_basemap_image(pdf, tile_result, area)
        pdf.image(tile_result.image_path, at: [area.left, area.top], width: area.width, height: area.height)
      end

      # Drawn after the route, so that the route doesn't hide any names. Stadia
      # tiles come with their names already in the basemap.
      def draw_basemap_labels(pdf, tile_result, area)
        return unless tile_result.labels_path

        pdf.image(tile_result.labels_path, at: [area.left, area.top], width: area.width, height: area.height)
      end

      def draw_route(pdf, all_coordinates, draw_range, tile_result, area)
        return if all_coordinates[draw_range].size < 2

        # Wide, mostly-transparent highlight band as the route's main body --
        # this is what needs to actually be transparent, so basemap labels
        # and road numbers stay legible underneath -- with a thin, more
        # solid centerline (surface-color-coded, see
        # draw_surface_coded_centerline) drawn on top for clear at-a-glance
        # tracing.
        draw_signal_band(pdf, tile_result, area)
        draw_surface_coded_centerline(pdf, all_coordinates, draw_range, tile_result, area)

        pdf.stroke_color('000000')
        pdf.line_width(1)
      end

      def draw_inset_route(pdf, all_coordinates, draw_range, tile_result, area)
        if route_style(tile_result).band_in_insets
          draw_route(pdf, all_coordinates, draw_range, tile_result, area)
        else
          draw_surface_coded_centerline(pdf, all_coordinates, draw_range, tile_result, area)
        end
      end

      # Keeps whatever the block draws inside the area: a route that leaves a
      # close-up box and comes back would otherwise be drawn across the page.
      def clip_to(pdf, area)
        x = pdf.bounds.absolute_left + area.left
        y = pdf.bounds.absolute_bottom + area.top - area.height

        pdf.save_graphics_state do
          # Prawn has no clipping method: this is the PDF "clip to rectangle".
          pdf.add_content(format('%<x>.3f %<y>.3f %<w>.3f %<h>.3f re W n', x: x, y: y, w: area.width, h: area.height))
          yield
        end
      end

      def route_style(tile_result)
        ROUTE_STYLES.fetch(tile_result.route_style)
      end

      # The stretches cover the whole route, so they are clipped to the area
      # rather than cut to the part of the route being drawn.
      def draw_signal_band(pdf, tile_result, area)
        width = route_style(tile_result).band_width

        clip_to(pdf, area) do
          @signal_stretches.each do |stretch|
            points = stretch.coordinates.map do |lon, lat|
              Renderer::Map::PageGeometry.to_page_point(tile_result, area, lon, lat)
            end
            draw_route_band(pdf, points, SIGNAL_PAINTS.fetch(stretch.status), width)
          end
        end
      end

      # Round joins, so a wide band doesn't grow spikes at sharp bends.
      def draw_route_band(pdf, points, paint, width)
        pdf.save_graphics_state do
          pdf.join_style = :round
          pdf.transparent(paint.opacity) do
            stroke_path(pdf, points, color: paint.color, width: width)
          end
        end
      end

      # Draws the route's thin centerline in segments colored by road
      # surface type (see Routing::MergeService / route.surfaces['values'])
      # instead of one flat color -- asphalt, gravel, a ferry water
      # crossing, etc become visually distinguishable at a glance. Falls
      # back to a flat default color for the whole line if this route has
      # no surface data at all.
      def draw_surface_coded_centerline(pdf, all_coordinates, draw_range, tile_result, area)
        segments = surface_segments
        line_width = route_style(tile_result).line_width

        if segments.blank?
          points = all_coordinates[draw_range].map do |lon, lat, *|
            Renderer::Map::PageGeometry.to_page_point(tile_result, area, lon, lat)
          end
          pdf.transparent(ROUTE_LINE_OPACITY) do
            stroke_path(pdf, points, color: Renderer::SurfaceStyling::DEFAULT_SURFACE_COLOR, width: line_width)
          end
          return
        end

        segments.each do |seg|
          seg_range = clamp_range(seg[:range], draw_range)
          next unless seg_range

          seg_points = all_coordinates[seg_range].map do |lon, lat, *|
            Renderer::Map::PageGeometry.to_page_point(tile_result, area, lon, lat)
          end
          next if seg_points.size < 2

          pdf.transparent(ROUTE_LINE_OPACITY) do
            stroke_path(pdf, seg_points, color: seg[:color], width: line_width)
          end
        end
      end

      # route.surfaces['values'] holds [start_idx, end_idx, surface_code]
      # triples indexed against the FULL route geometry -- resolved once
      # here (not per-page/per-inset) into {range:, color:} entries, since
      # the underlying data doesn't change between draws.
      def surface_segments
        @surface_segments ||= (@route.surfaces&.dig('values') || []).filter_map do |start_idx, end_idx, code|
          next if start_idx.nil? || end_idx.nil? || start_idx >= end_idx

          surface_type = Routes::SurfaceProfile::SURFACE_TYPES.key(code)
          { range: (start_idx..end_idx), color: Renderer::SurfaceStyling.color_for(surface_type) }
        end
      end

      # Intersection of a surface segment's global index range with the
      # range currently being drawn -- nil if they don't overlap at all.
      def clamp_range(seg_range, draw_range)
        start_idx = [seg_range.begin, draw_range.begin].max
        end_idx = [seg_range.end, draw_range.end].min
        return nil if start_idx >= end_idx

        start_idx..end_idx
      end

      def stroke_path(pdf, points, color:, width:)
        pdf.stroke_color(color)
        pdf.line_width(width)
        pdf.stroke do
          pdf.move_to(points.first)
          points[1..].each { |pt| pdf.line_to(pt) }
        end
      end

      # `route_points` -- the route line's own page-space points for this
      # same draw (main page or inset) -- is used to find each waypoint's
      # nearest point on the line and push its badge off to the side
      # rather than directly on top of it, with a two-line leader pointing
      # back at the true location. Pass [] (default) if no route line is
      # available to orient against; the badge then falls back to a fixed
      # upward offset.
      def draw_waypoints(pdf, waypoints, tile_result, area, route_points: [])
        waypoints.each do |wp|
          target = Renderer::Map::PageGeometry.to_page_point(tile_result, area, wp.lonlat.x, wp.lonlat.y)
          badge_center = offset_badge_center(target, route_points)
          icon_color = color_for(wp.waypoint_type)

          draw_leader(pdf, badge_center, target, icon_color)

          pdf.fill_color(icon_color)
          pdf.fill_circle(badge_center, WAYPOINT_ICON_RADIUS)
          pdf.stroke_color('FFFFFF')
          pdf.line_width(0.75)
          pdf.stroke_circle(badge_center, WAYPOINT_ICON_RADIUS)

          draw_waypoint_icon(pdf, icon_for(wp.waypoint_type), badge_center)
        end

        pdf.stroke_color('000000')
        pdf.line_width(1)
      end

      def offset_badge_center(target, route_points)
        return [target[0], target[1] + WAYPOINT_OFFSET_DISTANCE] if route_points.size < 2

        nearest_idx = nearest_route_index(target, route_points)
        base_angle = perpendicular_angle_at(route_points, nearest_idx)

        WAYPOINT_OFFSET_MAX_ATTEMPTS.times do |attempt|
          distance = WAYPOINT_OFFSET_DISTANCE * (1.0 + (attempt * 0.5))

          offset_angles(base_angle).each do |angle|
            candidate = translate_point(target, [Math.cos(angle), Math.sin(angle)], distance)
            return candidate unless badge_conflicts_with_route?(target, candidate, route_points, nearest_idx)
          end
        end

        # Nothing in the sweep came back fully clear even after widening --
        # fall back to the plain perpendicular at the base distance rather
        # than searching forever. Rare in practice (a genuinely dense
        # tangle of nearby roads/trails).
        translate_point(target, [Math.cos(base_angle), Math.sin(base_angle)], WAYPOINT_OFFSET_DISTANCE)
      end

      # Angle (radians) of the route's local outward normal at index idx --
      # used only as the PREFERRED starting direction for the sweep below
      # (cleanest visual relationship to the route), not as the sole
      # candidate.
      def perpendicular_angle_at(route_points, idx)
        before = route_points[[idx - 1, 0].max]
        after = route_points[[idx + 1, route_points.size - 1].min]

        dx = after[0] - before[0]
        dy = after[1] - before[1]
        return Math::PI / 2 if dx.zero? && dy.zero?

        Math.atan2(dx, -dy) # tangent rotated 90 degrees
      end

      # Candidate angles in preference order: the straight perpendicular
      # first, then alternating further out on each side, covering the
      # full circle if nothing closer works.
      def offset_angles(base_angle)
        step = WAYPOINT_OFFSET_ANGLE_STEP_DEG * Math::PI / 180.0
        steps = (Math::PI / step).ceil

        [base_angle] + (1..steps).flat_map { |i| [base_angle + (i * step), base_angle - (i * step)] }
      end

      # True if placing the badge at `center` would either have its
      # leader line cross the route, or have the badge circle itself
      # overlap some route point that isn't the one this waypoint is
      # actually sitting on (skipped via the exclude window).
      def badge_conflicts_with_route?(target, center, route_points, nearest_idx)
        leader_crosses_route?(target, center, route_points, nearest_idx) ||
          badge_overlaps_route?(center, route_points, nearest_idx)
      end

      # Point-to-SEGMENT distance, not point-to-vertex -- vertex-only
      # checking is a fine approximation at normal page zoom (vertices sit
      # close together in page-space), but insets zoom tightly into a
      # small area, spreading those same vertices far apart in inset
      # page-space. A badge can then sit right on the drawn line between
      # two vertices while both vertices are individually still farther
      # than BADGE_ROUTE_CLEARANCE away, passing a vertex-only check when
      # it visibly shouldn't.
      def badge_overlaps_route?(center, route_points, nearest_idx)
        clearance_sq = BADGE_ROUTE_CLEARANCE**2

        (0...route_points.size - 1).any? do |i|
          next false if (i - nearest_idx).abs <= LEADER_CROSSING_EXCLUDE_WINDOW ||
                        ((i + 1) - nearest_idx).abs <= LEADER_CROSSING_EXCLUDE_WINDOW

          distance_sq_point_to_segment(center, route_points[i], route_points[i + 1]) < clearance_sq
        end
      end

      # Squared distance from point `p` to the segment a->b (squared to
      # avoid a sqrt call per comparison -- callers compare against an
      # already-squared clearance threshold).
      def distance_sq_point_to_segment(p, a, b)
        ax, ay = a
        bx, by = b
        px, py = p

        abx = bx - ax
        aby = by - ay
        len_sq = (abx * abx) + (aby * aby)

        t = len_sq.zero? ? 0.0 : (((px - ax) * abx) + ((py - ay) * aby)) / len_sq
        t = t.clamp(0.0, 1.0)

        closest_x = ax + (t * abx)
        closest_y = ay + (t * aby)

        ((px - closest_x)**2) + ((py - closest_y)**2)
      end

      def translate_point(point, vector, distance)
        [point[0] + (vector[0] * distance), point[1] + (vector[1] * distance)]
      end

      def nearest_route_index(point, route_points)
        (0...route_points.size).min_by do |i|
          dx = route_points[i][0] - point[0]
          dy = route_points[i][1] - point[1]
          (dx * dx) + (dy * dy)
        end
      end

      # Segments within this many indices of the waypoint's own nearest
      # point are skipped when checking for crossings -- they pass close
      # enough to `from` (which sits right on the route) that a strict
      # intersection test would trigger on essentially every waypoint,
      # not just the genuinely-blocked-by-a-curve ones.
      LEADER_CROSSING_EXCLUDE_WINDOW = 2

      def leader_crosses_route?(from, to, route_points, nearest_idx)
        (0...route_points.size - 1).any? do |i|
          next false if (i - nearest_idx).abs <= LEADER_CROSSING_EXCLUDE_WINDOW

          segments_intersect?(from, to, route_points[i], route_points[i + 1])
        end
      end

      # Standard orientation-based strict segment intersection test
      # (endpoints touching does not count as crossing).
      def segments_intersect?(p1, p2, p3, p4)
        d1 = cross_product(p4[0] - p3[0], p4[1] - p3[1], p1[0] - p3[0], p1[1] - p3[1])
        d2 = cross_product(p4[0] - p3[0], p4[1] - p3[1], p2[0] - p3[0], p2[1] - p3[1])
        d3 = cross_product(p2[0] - p1[0], p2[1] - p1[1], p3[0] - p1[0], p3[1] - p1[1])
        d4 = cross_product(p2[0] - p1[0], p2[1] - p1[1], p4[0] - p1[0], p4[1] - p1[1])

        ((d1.positive? && d2.negative?) || (d1.negative? && d2.positive?)) &&
          ((d3.positive? && d4.negative?) || (d3.negative? && d4.positive?))
      end

      def cross_product(ax, ay, bx, by)
        (ax * by) - (ay * bx)
      end

      # Fills the wedge between the two leader lines with the waypoint's
      # own icon color -- rather than just stroking two lines -- with a
      # thin white outline for contrast against varied basemap colors,
      # matching the badge circle's own white ring. Drawn before the
      # badge itself so the badge visually covers where the wedge meets
      # the circle, like a map pin's tail emerging from behind it.
      def draw_leader(pdf, badge_center, target, color)
        angle_to_target = Math.atan2(target[1] - badge_center[1], target[0] - badge_center[0])
        spread = LEADER_SPREAD_DEG * Math::PI / 180.0

        anchor1 = [badge_center[0] + (WAYPOINT_ICON_RADIUS * Math.cos(angle_to_target + spread)),
                   badge_center[1] + (WAYPOINT_ICON_RADIUS * Math.sin(angle_to_target + spread))]
        anchor2 = [badge_center[0] + (WAYPOINT_ICON_RADIUS * Math.cos(angle_to_target - spread)),
                   badge_center[1] + (WAYPOINT_ICON_RADIUS * Math.sin(angle_to_target - spread))]

        pdf.fill_color(color)
        pdf.fill_polygon(anchor1, target, anchor2)

        pdf.stroke_color('FFFFFF')
        pdf.line_width(0.75)
        pdf.stroke do
          pdf.move_to(anchor1)
          pdf.line_to(target)
          pdf.line_to(anchor2)
        end

        pdf.fill_color(color)
        pdf.fill_circle(target, LEADER_TARGET_DOT_RADIUS)
        pdf.fill_color('000000')
        pdf.stroke_color('000000')
        pdf.line_width(1)
      end

      # Draws the white glyph centered on a waypoint's colored badge circle.
      # The offset here is a rough visual center, not a measured one
      # (Bootstrap icon glyphs draw from a baseline-left origin) -- nudge
      # WAYPOINT_ICON_SIZE/offsets if a specific glyph looks off-center at
      # your chosen radius.
      def draw_waypoint_icon(pdf, kind, center)
        char = ICON_CODEPOINTS[kind]
        return unless char

        pdf.fill_color('FFFFFF')
        pdf.font(ICON_FONT) do
          pdf.font_size(WAYPOINT_ICON_SIZE) do
            pdf.draw_text(char, at: [center[0] - (WAYPOINT_ICON_SIZE / 2.0), center[1] - (WAYPOINT_ICON_SIZE / 2.0)])
          end
        end
        pdf.fill_color('000000')
      end
    end
  end
end
