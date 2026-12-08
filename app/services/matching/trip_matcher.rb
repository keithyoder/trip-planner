# frozen_string_literal: true

module Matching
  # Snaps a saved trip's line to the road network and stores the result in
  # `matched_geom`. The raw `geom` is only read. A trip is matched in chunks, because one
  # request can only be so long; each chunk starts at the last point of the one before.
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

    COSTING = { 'walking' => 'pedestrian', 'running' => 'pedestrian', 'cycling' => 'bicycle' }.freeze
    DEFAULT_COSTING = 'auto'

    # offset_metres is the figure the limit was applied to; max_offset_metres is the worst point.
    Result = Struct.new(:status, :points_sent, :requests, :offset_metres, :max_offset_metres, keyword_init: true)
    Match = Struct.new(:line, :points_sent, :requests, :offset_metres, :max_offset_metres)

    def initialize(client: ValhallaClient.new)
      @client = client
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
                 offset_metres: found.offset_metres, max_offset_metres: found.max_offset_metres)
    end

    # The matched line for a trip, without saving it.
    # @return [Match] line is [lat, lon] pairs
    def match(trip_log)
      points = thin(raw_points(trip_log))
      costing = COSTING.fetch(TripLogs::TripMode.for(trip_log), DEFAULT_COSTING)
      pieces = chunk(points).map { |piece| match_chunk(piece, costing, trip_log) }
      build_match(pieces, points.size)
    end

    private

    def build_match(pieces, points_sent)
      Match.new(join(pieces.map(&:line)), points_sent, pieces.size,
                pieces.map(&:judged).max, pieces.map(&:worst).max)
    end

    def raw_points(trip_log)
      points = trip_log.coordinates.map(&:reverse) # GeoJSON is [lon, lat]
      raise Error, "Trip log #{trip_log.id} has no line to match" if points.size < 2

      points
    end

    # Each chunk's route ends where the next starts, so the point they share is kept once.
    def join(lines)
      lines.flatten(1).chunk_while { |a, b| a == b }.map(&:first)
    end

    Piece = Struct.new(:line, :judged, :worst)

    def match_chunk(piece, costing, trip_log)
      line = @client.trace_route(piece, costing: costing)
      offsets = piece.map { |point| Geometry.distance_to_line(point, line) }.sort
      judged = LENIENT_COSTINGS.include?(costing) ? percentile(offsets, OFFSET_PERCENTILE) : offsets.last
      if judged > MAX_OFFSET_METRES
        raise Error, "Match for trip log #{trip_log.id} is #{judged.round(1)} m from the track " \
                     "(limit #{MAX_OFFSET_METRES} m, #{costing}); keeping the raw line"
      end

      Piece.new(line, judged, offsets.last)
    end

    # @param sorted [Array<Float>] ascending
    def percentile(sorted, fraction)
      sorted[((sorted.size - 1) * fraction).round]
    end

    def thin(points)
      kept = [points.first]
      points.each { |point| kept << point if Geometry.metres(kept.last, point) >= THIN_METRES }
      kept << points.last unless kept.last == points.last
      kept
    end

    def chunk(points)
      starts = (0...(points.size - 1)).step(CHUNK_POINTS - 1)
      starts.map { |start| points[start, CHUNK_POINTS] }
    end
  end
end
