# frozen_string_literal: true

# Answers every request with the points it was given, moved east (across the track,
# which runs north) by `nudge_metres`: all of them, or only those at the `only` indexes.
# `extra` moves chosen points further, by index => metres.
# With `keep`, it answers with only that many of them, like a matcher that gives up part way.
class FakeValhallaClient
  METRES_PER_DEGREE = 111_320.0

  attr_reader :calls

  def initialize(nudge_metres: 0, only: nil, error: nil, keep: nil, extra: {})
    @nudge = nudge_metres
    @only = only
    @error = error
    @keep = keep
    @extra = extra
    @calls = []
  end

  def trace_route(points, costing:)
    raise @error if @error

    @calls << { points: points, costing: costing }
    answer = points.each_with_index.map { |(lat, lon), i| [lat, lon + east_degrees(lat, i)] }
    @keep ? answer.first(@keep) : answer
  end

  private

  def east_degrees(lat, index)
    return 0 if @only && !@only.include?(index)

    (@nudge + @extra.fetch(index, 0)) / (METRES_PER_DEGREE * Math.cos(lat * Math::PI / 180))
  end
end
