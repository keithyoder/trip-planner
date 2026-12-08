# frozen_string_literal: true

# Trips for the map matching tests.
module MatchingTripHelpers
  START = Time.utc(2026, 12, 8, 1, 53)
  METRES_PER_DEGREE = FakeValhallaClient::METRES_PER_DEGREE

  # A trip heading north, `count` points `step_m` apart.
  def trip_log(count:, step_m:)
    line = Array.new(count) { |i| [-34.9, -8.0 + (i * step_m / METRES_PER_DEGREE)] }
    TripLog.create!(start_time: START, end_time: START + 1.hour, geom: TripLog.build_linestring(line), data: {})
  end

  def phone_activity(activity)
    TelemetryLog.create!(mongo_id: "act-#{activity}", timestamp: START + 5.minutes,
                         data: { 'device' => 'keith', 'ios_activity' => activity,
                                 'gps_latitude' => -8.0, 'gps_longitude' => -34.9 })
  end
end
