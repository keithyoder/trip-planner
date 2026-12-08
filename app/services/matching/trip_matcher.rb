# frozen_string_literal: true

module Matching
  # Snaps a saved trip's line to the road network and stores the result in
  # `matched_geom`. The raw `geom` is only read.
  #
  # The matcher is asked about a thinned copy of the trip (one point per 15 m, in chunks
  # of 300 because a request can only be so long), and answers with the road-following
  # route. Every raw point is then put on that route (Matching::Snapper), so the stored
  # line has exactly the vertices of the raw one, in the same order: vertex i is the
  # snapped position of the log recorded at point_times[i].
  #
  # The first and last HOLD_OUT_METRES of a trip are not matched: a trip starts and ends
  # in car parks, driveways and private roads that the road network does not have, and
  # a match that has to start there either fails or drags the car onto the street it
  # never drove on. Those points keep their raw positions in the stored line.
  class TripMatcher
    # Consecutive points closer than this add detail the matcher cannot use (GPS noise
    # is a few metres), only a longer request.
    THIN_METRES = 15
    CHUNK_POINTS = 300
    # A match that moves points further than this is not trusted: the road network may
    # be missing the way we actually took (a footpath, an unmapped track), and the raw
    # line is then the better record.
    MAX_OFFSET_METRES = 15
    # On foot the phone's track is noisy (its own accuracy is 5 to 15 m), so a lone point
    # can sit well off the street we walked on. Walks are judged by this share of their
    # points, not by the worst one; a car, tracked by the Pi, is judged by the worst.
    LENIENT_COSTINGS = %w[pedestrian].freeze
    OFFSET_PERCENTILE = 0.95
    # How much of each end of a trip is left as recorded. At most a quarter of the trip,
    # so a short walk still has something to match.
    HOLD_OUT_METRES = 100
    # The matcher sometimes follows only the first few points and then gives up on the
    # rest, which would otherwise show up as an offset of kilometres.
    MIN_ROUTE_SHARE = 0.5

    COSTING = { 'walking' => 'pedestrian', 'running' => 'pedestrian', 'cycling' => 'bicycle' }.freeze
    DEFAULT_COSTING = 'auto'

    # offset_metres is the figure the limit was applied to; max_offset_metres is the worst point.
    # held_out_points is how many points, at the two ends together, kept their raw position.
    Result = Struct.new(:status, :points_sent, :requests, :offset_metres, :max_offset_metres, :held_out_points,
                        keyword_init: true)
    # line is the snapped [lat, lon] for each raw point, in order.
    Match = Struct.new(:line, :points_sent, :requests, :offset_metres, :max_offset_metres, :held_out_points)
    Piece = Struct.new(:snapped, :judged, :worst)

    def initialize(client: ValhallaClient.new, hold_out_metres: HOLD_OUT_METRES)
      @client = client
      @hold_out_metres = hold_out_metres
    end

    # @param force [Boolean] match again a trip that already has a match
    # @return [Result] status :matched, or :already_matched when nothing was done
    # @raise [Matching::Error] when the matcher fails or its answer is not trusted; the
    #   trip is left as it was
    def call(trip_log, force: false)
      return Result.new(status: :already_matched) if trip_log.matched_at && !force

      found = match(trip_log)
      trip_log.update!(matched_geom: TripLog.build_linestring(found.line.map(&:reverse)), matched_at: Time.current)
      Result.new(status: :matched, points_sent: found.points_sent, requests: found.requests,
                 offset_metres: found.offset_metres, max_offset_metres: found.max_offset_metres,
                 held_out_points: found.held_out_points)
    end

    # The matched line for a trip, without saving it.
    # @return [Match]
    def match(trip_log)
      raw = raw_points(trip_log)
      first, last = matched_bounds(raw, trip_log)
      middle = raw[first..last]
      sent = thin(middle)
      costing = COSTING.fetch(TripLogs::TripMode.for(trip_log), DEFAULT_COSTING)
      pieces = chunk(sent).map { |indexes| match_chunk(middle, indexes, costing, trip_log) }
      build_match(pieces, raw, first..last, sent.size)
    end

    private

    def raw_points(trip_log)
      points = trip_log.coordinates.map(&:reverse) # GeoJSON is [lon, lat]
      raise Error, "Trip log #{trip_log.id} has no line to match" if points.size < 2

      points
    end

    # The indexes of the first and last point that are matched: those at least the hold-out
    # distance in from each end of the trip.
    def matched_bounds(raw, trip_log)
      along = Geometry.metres_along(raw)
      hold = [@hold_out_metres, along.last / 4].min
      first = along.index { |d| d >= hold }
      last = along.rindex { |d| along.last - d >= hold }
      raise Error, "Trip log #{trip_log.id} has nothing left to match once its ends are held out" if last <= first

      [first, last]
    end

    # Matches the stretch of the trip between two sent points and snaps every raw point
    # in it onto the route.
    def match_chunk(raw, indexes, costing, trip_log)
      route = route_for(indexes.map { |i| raw[i] }, costing, trip_log)
      stretch = raw[indexes.first..indexes.last]
      snapped = Snapper.new(route).snap(stretch)
      offsets = stretch.zip(snapped).map { |point, spot| Geometry.metres(point, spot) }.sort
      Piece.new(snapped, check(offsets, costing, trip_log), offsets.last)
    end

    def route_for(sent, costing, trip_log)
      route = @client.trace_route(sent, costing: costing)
      check_coverage(route, sent, trip_log)
      route
    end

    def check_coverage(route, sent, trip_log)
      followed = Geometry.metres_along(route).last
      asked = Geometry.metres_along(sent).last
      return if followed >= asked * MIN_ROUTE_SHARE

      raise Error, "Matcher followed only #{followed.round} m of #{asked.round} m of trip log #{trip_log.id}; " \
                   'keeping the raw line'
    end

    # The offset the limit is applied to; refuses the match if it is over.
    def check(sorted_offsets, costing, trip_log)
      judged = judged_offset(sorted_offsets, costing)
      refuse(trip_log, judged, costing) if judged > MAX_OFFSET_METRES
      judged
    end

    def judged_offset(sorted_offsets, costing)
      return sorted_offsets.last unless LENIENT_COSTINGS.include?(costing)

      sorted_offsets[((sorted_offsets.size - 1) * OFFSET_PERCENTILE).round]
    end

    def refuse(trip_log, offset, costing)
      raise Error, "Match for trip log #{trip_log.id} is #{offset.round(1)} m from the track " \
                   "(limit #{MAX_OFFSET_METRES} m, #{costing}); keeping the raw line"
    end

    # A stretch after the first begins at the point the one before ended on, which that
    # one has already snapped, so its first point is dropped. The held-out ends go back on
    # as recorded.
    def build_match(pieces, raw, matched, sent_count)
      line = with_ends_back(raw, matched, pieces)
      raise Error, "Snapped #{line.size} points for a line of #{raw.size}" unless line.size == raw.size

      Match.new(line, sent_count, pieces.size, pieces.map(&:judged).max, pieces.map(&:worst).max,
                raw.size - matched.size)
    end

    def with_ends_back(raw, matched, pieces)
      snapped = pieces.each_with_index.flat_map { |piece, i| i.zero? ? piece.snapped : piece.snapped.drop(1) }
      raw[0...matched.first] + snapped + raw[(matched.last + 1)..]
    end

    # The indexes of the points worth sending: the first, then each one at least
    # THIN_METRES from the last one kept, and the last.
    def thin(points)
      kept = [0]
      points.each_index { |i| kept << i if Geometry.metres(points[kept.last], points[i]) >= THIN_METRES }
      kept << (points.size - 1) unless kept.last == points.size - 1
      kept
    end

    # Runs of at most CHUNK_POINTS indexes, each starting at the last index of the one before.
    def chunk(indexes)
      (0...(indexes.size - 1)).step(CHUNK_POINTS - 1).map { |start| indexes[start, CHUNK_POINTS] }
    end
  end
end
