# app/services/renderer/map/page_geometry.rb
# frozen_string_literal: true

module Renderer
  module Map
    # Pure route/page geometry math shared by Renderer::Map::Pdf and
    # Renderer::Map::Inset -- no Prawn calls, no @route dependency, no
    # instance state. Every method here is a plain function of its
    # arguments, called as Renderer::Map::PageGeometry.method_name(...).
    module PageGeometry
      KM_PER_DEG_LAT = 110.574
      # Margin left around the route on a map page, as a share of its extent.
      PAGE_PAD_FRACTION = 0.10

      module_function

      # Landscape if the given coordinates are wider than they are tall,
      # portrait otherwise.
      def choose_orientation(coordinates)
        lons = coordinates.map { |c| c[0] }
        lats = coordinates.map { |c| c[1] }
        lon_min, lon_max = lons.minmax
        lat_min, lat_max = lats.minmax

        mid_lat = (lat_min + lat_max) / 2.0
        km_per_deg_lon = KM_PER_DEG_LAT * Math.cos(mid_lat * Math::PI / 180)
        width_km = (lon_max - lon_min) * km_per_deg_lon
        height_km = (lat_max - lat_min) * KM_PER_DEG_LAT

        width_km > height_km ? :landscape : :portrait
      end

      # Walks the route accumulating a running bounding box; the moment the
      # NEXT point would push its width or height past max_span_km, the
      # current page is cut at the PREVIOUS point instead, and the next page
      # starts from that same shared point -- so consecutive pages connect
      # naturally with no gap, rather than needing a separate overlap step.
      # Returns index Ranges into `coordinates`, not coordinate slices.
      def split_into_segments(coordinates, max_span_km)
        return [(0...coordinates.size)] if coordinates.size < 2

        ranges = []
        seg_start_idx = 0
        i = 1

        lon_min = lon_max = coordinates[0][0]
        lat_min = lat_max = coordinates[0][1]

        while i < coordinates.size
          lon = coordinates[i][0]
          lat = coordinates[i][1]
          candidate_lon_min = [lon_min, lon].min
          candidate_lon_max = [lon_max, lon].max
          candidate_lat_min = [lat_min, lat].min
          candidate_lat_max = [lat_max, lat].max

          mid_lat = (candidate_lat_min + candidate_lat_max) / 2.0
          km_per_deg_lon = KM_PER_DEG_LAT * Math.cos(mid_lat * Math::PI / 180)
          width_km = (candidate_lon_max - candidate_lon_min) * km_per_deg_lon
          height_km = (candidate_lat_max - candidate_lat_min) * KM_PER_DEG_LAT

          if (width_km > max_span_km || height_km > max_span_km) && i > seg_start_idx + 1
            ranges << (seg_start_idx...i)
            seg_start_idx = i - 1
            lon_min = lon_max = coordinates[seg_start_idx][0]
            lat_min = lat_max = coordinates[seg_start_idx][1]
            # don't advance i -- re-check this same point against the reset bbox
          else
            lon_min = candidate_lon_min
            lon_max = candidate_lon_max
            lat_min = candidate_lat_min
            lat_max = candidate_lat_max
            i += 1
          end
        end

        ranges << (seg_start_idx...coordinates.size)
        ranges
      end

      # Extends a segment's index range backward/forward along the FULL
      # route until it exceeds the given (already padded/aspect-matched)
      # bbox on both ends -- one point past the edge of what's actually
      # visible, so a drawn line runs off the page rather than stopping
      # short of it.
      def extend_range_to_bbox(all_coordinates, range, bbox)
        start_idx = range.begin
        while start_idx > 0
          break unless within_bbox_coords?(all_coordinates[start_idx], bbox)

          start_idx -= 1
        end

        end_idx = range.max
        while end_idx < all_coordinates.size - 1
          break unless within_bbox_coords?(all_coordinates[end_idx], bbox)

          end_idx += 1
        end

        start_idx..end_idx
      end

      def within_bbox_coords?(coord, bbox)
        lon = coord[0]
        lat = coord[1]
        lon.between?(bbox[:lon_min], bbox[:lon_max]) && lat.between?(bbox[:lat_min], bbox[:lat_max])
      end

      def within_bbox?(waypoint, bbox)
        waypoint.lonlat.x.between?(bbox[:lon_min], bbox[:lon_max]) &&
          waypoint.lonlat.y.between?(bbox[:lat_min], bbox[:lat_max])
      end

      # The area a map page shows: the route with a margin, widened to take in
      # any stop set a little back from the road.
      #
      # @return [Array(Hash, Array)] the bbox, and the stops that are on the page
      def page_bbox(coordinates, waypoints, area)
        # First from the route alone, to decide which stops are in play.
        route_only = compute_bbox(coordinates, [], area, pad_fraction: PAGE_PAD_FRACTION)
        on_page = waypoints.select { |waypoint| within_bbox?(waypoint, route_only) }

        [compute_bbox(coordinates, on_page, area, pad_fraction: PAGE_PAD_FRACTION), on_page]
      end

      def compute_bbox(coordinates, waypoints, area, pad_fraction:)
        lons = coordinates.map { |c| c[0] }
        lats = coordinates.map { |c| c[1] }
        waypoints.each do |wp|
          lons << wp.lonlat.x
          lats << wp.lonlat.y
        end

        lon_min, lon_max = lons.minmax
        lat_min, lat_max = lats.minmax
        lon_pad = (lon_max - lon_min) * pad_fraction
        lat_pad = (lat_max - lat_min) * pad_fraction

        match_aspect_ratio(lon_min - lon_pad, lon_max + lon_pad, lat_min - lat_pad, lat_max + lat_pad, area)
      end

      # Widens whichever geographic dimension is needed so the bbox's aspect
      # ratio matches the given area's, using a local km-per-degree
      # approximation. `area` only needs .width/.height, so this works for
      # a page's own Prawn bounds or a small InsetArea alike.
      def match_aspect_ratio(lon_min, lon_max, lat_min, lat_max, area)
        mid_lat = (lat_min + lat_max) / 2.0
        km_per_deg_lon = KM_PER_DEG_LAT * Math.cos(mid_lat * Math::PI / 180)

        width_km = (lon_max - lon_min) * km_per_deg_lon
        height_km = (lat_max - lat_min) * KM_PER_DEG_LAT
        target_ratio = area.width / area.height
        current_ratio = width_km / height_km

        if current_ratio < target_ratio
          new_width_km = height_km * target_ratio
          extra_deg = (new_width_km - width_km) / km_per_deg_lon / 2.0
          lon_min -= extra_deg
          lon_max += extra_deg
        else
          new_height_km = width_km / target_ratio
          extra_deg = (new_height_km - height_km) / KM_PER_DEG_LAT / 2.0
          lat_min -= extra_deg
          lat_max += extra_deg
        end

        { lon_min: lon_min, lon_max: lon_max, lat_min: lat_min, lat_max: lat_max }
      end

      # Converts a lon/lat into a page point (PDF points, bottom-left
      # origin) aligned with a basemap image placed via draw_basemap_image
      # -- both derive from the same WebMercator pixel space and the same
      # crop. `area` only needs .left/.top/.width/.height.
      def to_page_point(tile_result, area, lon, lat)
        px, py = tile_result.mercator.lonlat_to_pixel(lon, lat)
        origin_x, origin_y = tile_result.crop_origin

        frac_x = (px - origin_x) / tile_result.pixel_width
        frac_y = (py - origin_y) / tile_result.pixel_height # increases southward, like the image

        [area.left + (frac_x * area.width), area.top - (frac_y * area.height)]
      end

      def haversine_km(lat1, lon1, lat2, lon2)
        r = 6371.0
        d_lat = (lat2 - lat1) * Math::PI / 180
        d_lon = (lon2 - lon1) * Math::PI / 180
        a = (Math.sin(d_lat / 2)**2) +
            (Math.cos(lat1 * Math::PI / 180) * Math.cos(lat2 * Math::PI / 180) * (Math.sin(d_lon / 2)**2))
        r * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
      end
    end
  end
end
