# frozen_string_literal: true

module Matching
  # Flat-earth distances in metres between [lat, lon] points: longitude is scaled by the
  # cosine of the latitude. Plenty over the few hundred metres a matched chunk spans.
  module Geometry
    METRES_PER_DEGREE = 111_320.0

    # @return [Float] metres between two [lat, lon] points
    def self.metres(from, to)
      north = (to[0] - from[0]) * METRES_PER_DEGREE
      east = (to[1] - from[1]) * METRES_PER_DEGREE * Math.cos(from[0] * Math::PI / 180)
      Math.hypot(east, north)
    end

    # @return [Array<Float>] for each [lat, lon] point, the metres travelled to reach it from the first
    def self.metres_along(points)
      points.each_cons(2).each_with_object([0.0]) { |(from, to), along| along << (along.last + metres(from, to)) }
    end

    # How far along the segment from-to a point projects, as a fraction from 0 (at from)
    # to 1 (at to); a point beyond an end counts as that end.
    def self.fraction_on_segment(point, from, to)
      scale = Math.cos(point[0] * Math::PI / 180)
      start = offset(from, point, scale)
      direction = offset(to, point, scale).zip(start).map { |end_value, start_value| end_value - start_value }
      fraction_along(start, direction)
    end

    # The point a fraction of the way from one [lat, lon] to another.
    def self.interpolate(from, to, fraction)
      [from[0] + ((to[0] - from[0]) * fraction), from[1] + ((to[1] - from[1]) * fraction)]
    end

    # @param point [Array(Float, Float)] [lat, lon]
    # @param line [Array<Array(Float, Float)>] at least two [lat, lon] points
    # @return [Float] metres from the point to the nearest spot on the line
    def self.distance_to_line(point, line)
      line.each_cons(2).map { |from, to| distance_to_segment(point, from, to) }.min
    end

    def self.distance_to_segment(point, from, to)
      scale = Math.cos(point[0] * Math::PI / 180)
      Math.hypot(*closest_on_segment(offset(from, point, scale), offset(to, point, scale)))
    end

    # The spot on the segment a-b nearest to the origin, as [east, north] metres.
    def self.closest_on_segment(from, to)
      direction = to.zip(from).map { |end_value, start_value| end_value - start_value }
      along = fraction_along(from, direction)
      from.zip(direction).map { |start_value, step| start_value + (along * step) }
    end

    # How far along the segment (0 to 1) the point nearest the origin lies.
    def self.fraction_along(from, direction)
      length_squared = direction.sum { |value| value * value }
      return 0 if length_squared.zero?

      (-from.zip(direction).sum { |a, b| a * b } / length_squared).clamp(0, 1)
    end

    # [east, north] metres of a point from the origin.
    def self.offset(point, origin, scale)
      [(point[1] - origin[1]) * METRES_PER_DEGREE * scale, (point[0] - origin[0]) * METRES_PER_DEGREE]
    end
    private_class_method :distance_to_segment, :closest_on_segment, :fraction_along, :offset
  end
end
