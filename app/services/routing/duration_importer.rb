# frozen_string_literal: true

module Routing
  # Stamps cumulative travel time (in seconds) into the M dimension of each
  # coordinate in a route's LineString geometry.
  #
  # == Background
  #
  # ORS returns a 3D geometry (XYZ = lon/lat/elevation). This service adds a
  # fourth dimension (M) representing elapsed time from the trip start, turning
  # the geometry into a 4D XYZM LineString. This allows later spatial queries
  # to answer "where was the vehicle at time T?" by interpolating along the line.
  #
  # == Algorithm
  #
  # ORS segments map 1:1 with the gaps between waypoints. For each segment:
  #   1. Add the waypoint's stop delay (e.g. 15 min fuel stop) to the running total.
  #   2. Walk each step within the segment, computing elapsed time from
  #      its duration spread over its points by line length, accumulated into the M value of each point.
  #
  # Single-point steps (way_points.first == way_points.last) are skipped because
  # there is no preceding point to measure distance from — except for the final
  # arrival step, which is stamped with the current elapsed time so that
  # build_arrival_time can read the M value of the last coordinate.
  #
  # == Usage
  #
  #   Routing::DurationImporter.new(route).import
  #
  # The route must have:
  #   - +geom+     a 3D LineString (populated by MergeService)
  #   - +segments+ the ORS segments JSON (populated by MergeService)
  #   - +waypoints+ ordered waypoints with optional +delay+ values (seconds)
  #
  class DurationImporter
    GEO_FACTORY = RGeo::Geographic.spherical_factory(srid: 4326)

    # @param route [Route]
    def initialize(route)
      @route = route
    end

    # Runs the import and persists the stamped geometry.
    #
    # @return [void]
    def import
      coordinates = stamp_coordinates
      persist(coordinates)
    end

    private

    # Walks segments and steps, returning the full coordinate array with M values
    # set to cumulative elapsed seconds.
    #
    # Coordinates are read directly from PostGIS via ST_AsGeoJSON rather than
    # through RGeo, which drops points on 4D geometries.
    #
    # @return [Array<Array<Numeric>>] coordinate tuples [x, y, z, m]
    def stamp_coordinates
      line = RGeo::GeoJSON.encode(@route.geom)
      coords = line['coordinates']
      all_waypoints = @route.waypoints.to_a
      elapsed = 0.0

      # Pre-departure delay at the first waypoint
      elapsed += all_waypoints.first.delay.to_f if all_waypoints.first

      # Each segment corresponds to one consecutive waypoint pair.
      # arriving_waypoints[i] is the waypoint at the end of segment[i].
      arriving_waypoints = all_waypoints[1..]

      @route.segments.each_with_index do |segment, i|
        segment_start = elapsed
        last_stamped = nil

        segment['steps'].each do |step|
          first_idx = step['way_points'].first
          last_idx  = step['way_points'].last

          next if first_idx >= last_idx

          elapsed = stamp_step(coords, first_idx, last_idx, elapsed, step['duration'].to_f)
          last_stamped = last_idx
        end

        # Google's leg duration includes waiting for a departure, which no step
        # carries. Put it on the leg's last point so arrival matches the segment total.
        target = segment_start + segment['duration'].to_f
        if last_stamped && target > elapsed
          coords[last_stamped][3] = target
          elapsed = target
        end

        # Only accumulate stop delays at display waypoints — routing waypoints
        # are transparent pass-throughs with no stop time.
        arriving_wp = arriving_waypoints[i]
        elapsed += arriving_wp.delay.to_f if arriving_wp && !arriving_wp.routing?
      end

      coords
    end

    # Spreads a step's duration over its points in proportion to the line length
    # between them, so the step's last point lands exactly on start + duration.
    # (Distance / speed would use the drawn line's length against the router's
    # reported step distance, and the mismatch added up over a day.)
    #
    # @return [Float] elapsed seconds at the end of the step
    def stamp_step(coords, first_idx, last_idx, elapsed, duration)
      lengths = (first_idx + 1..last_idx).map { |idx| distance_between(coords[idx], coords[idx - 1]) }
      total = lengths.sum
      walked = 0.0
      (first_idx + 1..last_idx).each_with_index do |idx, n|
        walked += lengths[n]
        share = total.zero? ? (n + 1).fdiv(lengths.size) : walked / total
        coords[idx][3] = elapsed + (duration * share)
      end
      elapsed + duration
    end

    # Persists the stamped coordinates as a LINESTRING ZM geography.
    #
    # Written as raw SQL because RGeo does not support 4D geometries natively.
    #
    # @param coordinates [Array<Array<Numeric>>]
    # @return [void]
    def persist(coordinates)
      wkt = build_linestring_zm(coordinates)

      Route.connection.exec_update(
        Route.sanitize_sql(
          [
            'UPDATE routes SET geom = ST_GeomFromText(:geom)::geography WHERE id = :id',
            { id: @route.id, geom: wkt }
          ]
        )
      )
    end

    # Calculates the spherical distance in metres between two coordinate tuples.
    #
    # @param pt1 [Array] [x, y, ...]
    # @param pt2 [Array] [x, y, ...]
    # @return [Float] distance in metres
    def distance_between(pt1, pt2)
      GEO_FACTORY.point(pt1[0], pt1[1])
                 .distance(GEO_FACTORY.point(pt2[0], pt2[1]))
    end

    # Builds a LINESTRING ZM WKT string from a coordinate array.
    # Ensures every point has X, Y, Z, M — defaulting Z and M to 0 if missing.
    #
    # @param coordinates [Array<Array<Numeric>>]
    # @return [String] WKT LINESTRING ZM (...)
    def build_linestring_zm(coordinates)
      points = coordinates.map do |c|
        x, y, z, m = c
        "#{x} #{y} #{z || 0} #{m || 0}"
      end.join(', ')
      "LINESTRING ZM (#{points})"
    end
  end
end
