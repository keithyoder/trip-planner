# frozen_string_literal: true

module Matching
  # Puts each GPS point of a trip on the matched route, one for one: point i of the input
  # becomes point i of the output, so anything recorded for a point (its time, its
  # speed) still belongs to the same vertex of the snapped line.
  #
  # Points are snapped in order and never go backwards along the route. A route that
  # passes the same place twice (an out-and-back, a loop) would otherwise let a point
  # snap to the wrong pass, since both are equally near. Each point may only be a little
  # further along than the last one, in proportion to how far we really moved.
  class Snapper
    # A point may land this many times its own step ahead of the last one...
    FORWARD_FACTOR = 3
    # ...plus this many metres, for a point whose step was zero or lost to GPS noise.
    FORWARD_SLACK_METRES = 30

    Candidate = Struct.new(:spot, :distance, :along)

    # One stretch of the route, and where it starts, in metres along the route.
    Segment = Struct.new(:from, :to, :start, :metres) do
      # Where a distance along the route falls within this stretch, as a fraction clamped to it.
      def fraction_at(along)
        metres.zero? ? 0 : ((along - start) / metres).clamp(0, 1)
      end
    end

    # @param route [Array<Array(Float, Float)>] the matched route, [lat, lon], at least two
    def initialize(route)
      @route = route
      @cumulative = cumulative_metres(route)
    end

    # @param points [Array<Array(Float, Float)>] [lat, lon], in the order they were recorded
    # @return [Array<Array(Float, Float)>] the same number of points, on the route
    def snap(points)
      along = 0.0
      points.each_with_index.map do |point, index|
        step = index.zero? ? 0 : Geometry.metres(points[index - 1], point)
        best = nearest(point, [along, along + (step * FORWARD_FACTOR) + FORWARD_SLACK_METRES])
        along = best.along
        best.spot
      end
    end

    private

    def cumulative_metres(route)
      route.each_cons(2).reduce([0.0]) { |sums, (from, to)| sums << (sums.last + Geometry.metres(from, to)) }
    end

    # The candidate on the route nearest the point, between two distances along the route.
    def nearest(point, window)
      candidates = segments_in(window).map { |index| candidate_on(segment(index), point, window) }
      candidates.min_by(&:distance) || raise(Error, "The matched route has nothing between #{window.map(&:round)} m")
    end

    def segments_in(window)
      first = [@cumulative.bsearch_index { |sum| sum > window.first }.to_i - 1, 0].max
      (first...(@route.size - 1)).take_while { |index| @cumulative[index] <= window.last }
    end

    def segment(index)
      Segment.new(@route[index], @route[index + 1], @cumulative[index], @cumulative[index + 1] - @cumulative[index])
    end

    def candidate_on(segment, point, window)
      low, high = window.map { |along| segment.fraction_at(along) }
      fraction = Geometry.fraction_on_segment(point, segment.from, segment.to).clamp(low, high)
      spot = Geometry.interpolate(segment.from, segment.to, fraction)
      Candidate.new(spot, Geometry.metres(point, spot), segment.start + (fraction * segment.metres))
    end
  end
end
