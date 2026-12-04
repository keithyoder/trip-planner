# frozen_string_literal: true

# In-memory waypoints and ORS-style segments, one segment between each pair, for
# code that totals or lists a route's legs. Nothing is saved.
module LegHelpers
  # Each stop is [waypoint_type, profile it is reached by].
  def leg_waypoints(*stops)
    stops.each_with_index.map do |(type, profile), i|
      Waypoint.new(name: "wp#{i}", sequence: i, waypoint_type: type, profile: profile)
    end
  end

  # One segment per length, ending in the zero-length "arrive" step ORS adds.
  def leg_segments(*metres)
    metres.map do |length|
      { 'distance' => length, 'duration' => length / 10,
        'steps' => [{ 'instruction' => "go #{length}", 'distance' => length, 'duration' => length / 10,
                      'way_points' => [0, 1] },
                    { 'instruction' => "arrive #{length}", 'distance' => 0, 'duration' => 0,
                      'way_points' => [1, 1] }] }
    end
  end

  def leg_route(waypoints, segments)
    route = Route.new(segments: segments, waypoint_start: waypoints.first, waypoint_end: waypoints.last)
    route.define_singleton_method(:waypoints) { waypoints }
    route
  end
end
