# frozen_string_literal: true

module Matching
  # Which points of a matched stretch should stay where they were recorded.
  #
  # Where the road network cannot take us, as at a U-turn through a gap that is not
  # mapped, the matcher draws a detour and the snapper then pulls the points onto it.
  # A point that far from its snapped position was not on that detour. It stays as
  # recorded, and so do the points on either side of it within a margin: they are close
  # enough to the detour to be snapped, but onto the wrong piece of road.
  module Unmatched
    # @param points [Array<Array(Float, Float)>] [lat, lon] of the stretch, in order
    # @param offsets [Array<Float>] metres each point was moved by snapping
    # @param limit [Numeric] a point moved further than this is not on the matched route
    # @param margin [Numeric] metres of track on either side of such a point to keep as well
    # @return [Array<Integer>] indexes of the points to leave as recorded, in order
    def self.indexes(points, offsets, limit:, margin:)
      along = Geometry.metres_along(points)
      far = offsets.each_index.select { |i| offsets[i] > limit }
      far.flat_map { |i| points.each_index.select { |j| (along[j] - along[i]).abs <= margin } }.uniq.sort
    end

    # How much of the track the points over the limit stand for: each one takes half the
    # distance to its neighbour on either side. Counted in metres, not points, because a stop
    # logs many points close together and would otherwise outweigh a long drive.
    # @return [Float] metres of track
    def self.metres(points, offsets, limit:)
      along = Geometry.metres_along(points)
      offsets.each_index.select { |i| offsets[i] > limit }.sum do |i|
        (along[[i + 1, along.size - 1].min] - along[[i - 1, 0].max]) / 2
      end
    end

    # @return [Float] the part of the track (0 to 1) that is over the limit, by `metres`
    def self.share(points, offsets, limit:)
      total = Geometry.metres_along(points).last
      total.positive? ? metres(points, offsets, limit: limit) / total : 0.0
    end

    # @param snapped [Array] the stretch's snapped points
    # @param points [Array] the stretch's points as recorded
    # @param indexes [Array<Integer>] the points to put back as recorded
    # @return [Array] the stretch as it should be stored
    def self.restore(snapped, points, indexes)
      snapped.each_with_index.map { |spot, i| indexes.include?(i) ? points[i] : spot }
    end

    # The first and last point left after the trip's two ends, `hold` metres of track each,
    # are held out; nil when nothing is left.
    # @param points [Array<Array(Float, Float)>] [lat, lon] of the whole trip
    def self.bounds(points, hold)
      along = Geometry.metres_along(points)
      hold = [hold, along.last / 4].min
      first = along.index { |d| d >= hold }
      last = along.rindex { |d| along.last - d >= hold }
      [first, last] if last > first
    end
  end
end
