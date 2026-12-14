# frozen_string_literal: true

module TripLogs
  # How we were moving on a trip, from the telemetry recorded during its hours. Read by
  # the trip popup (to name it) and by map matching (to pick a routing profile).
  class TripMode
    # How the phone says we were moving, from most to least informative. "unknown" and
    # "stationary" say nothing about the trip, so they never name its mode.
    MOVING_ACTIVITIES = %w[automotive driving walking running cycling].freeze

    # @param trip_log [TripLog]
    # @return [String, nil] 'driving', 'ferry', 'taxi', 'walking', 'running', 'cycling', or nil
    #   when no telemetry covers the trip
    def self.for(trip_log)
      new(trip_log).key
    end

    def initialize(trip_log)
      @trip_log = trip_log
    end

    # The activity the phone reported most while the trip ran. A trip with no phone
    # activity at all was recorded by the Pi, which sits in the car. The phone says
    # "automotive" in a taxi and in our own car alike, so a phone-reported vehicle trip
    # is only our car when the Pi was moving during it.
    def key
      # First, as the phone on deck says nothing about the car under it.
      return 'ferry' if carried?

      activity = phone_activity
      return ('driving' if logs_during.from_pi.exists?) unless activity
      return activity unless Dashboard::Situation::VEHICLE_MODES.include?(activity)

      car_moving? ? 'driving' : 'taxi'
    end

    private

    attr_reader :trip_log

    # Mostly moving with the engine off, for long enough to be a crossing.
    def carried?
      return false if trip_log.end_time - trip_log.start_time < Telemetry::CarState::FERRY_AFTER

      moving = logs_during.from_pi.field_greater_than('gps_speed', Dashboard::Situation::CAR_MOVING_MPS)
      engine_off = moving.where("COALESCE((data->>'obd_rpm')::float, 0) <= 0")
                         .where("data->>'obd_battery_voltage' IS NOT NULL OR data->>'obd_rpm' IS NOT NULL")

      engine_off.count * 2 > moving.count
    end

    def car_moving?
      logs_during.from_pi.field_greater_than('gps_speed', Dashboard::Situation::CAR_MOVING_MPS).exists?
    end

    def phone_activity
      logs_during.where("data->>'ios_activity' IN (?)", MOVING_ACTIVITIES)
                 .group("data->>'ios_activity'").count.max_by { |_, count| count }&.first
    end

    def logs_during
      TelemetryLog.between(trip_log.start_time, trip_log.end_time)
    end
  end
end
