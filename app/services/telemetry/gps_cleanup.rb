# frozen_string_literal: true

module Telemetry
  # Runs GpsFilter over logs already stored, for one day, and rebuilds the trips
  # that were drawn from what it rejects. Restart telemetry-sync afterwards: it
  # caches the day's trips and would save the old ones again.
  class GpsCleanup
    Result = Data.define(:logs, :removed_trips, :trips)

    def initialize(date, zone: TelemetryLog.timezone_on(date))
      @day = Time.find_zone!(zone).local(date.year, date.month, date.day).all_day
    end

    # @param dry_run [Boolean] count what would change, and change nothing
    def call(dry_run: false)
      rejected = rejected_logs
      stale = trips_drawn_from(rejected)
      return Result.new(logs: rejected.size, removed_trips: stale, trips: []) if dry_run

      TelemetryLog.transaction do
        rejected.each { |log| log.update!(data: GpsFilter.apply(log.data, at: log.timestamp)) }
        stale.each(&:destroy!)
        Result.new(logs: rejected.size, removed_trips: stale, trips: rebuild)
      end
    end

    private

    # Saves only what fills the holes. The detector can start an untouched trip a
    # second away from where the live service did, and as start_time is what tells
    # trips apart, saving it again would give the day that drive twice.
    def rebuild
      kept = TripLog.where(start_time: @day).to_a
      detector = TripDetector.new
      found = detector.detect_trips(start_date: @day.begin, end_date: @day.end, use_cache: false)
      detector.save_trips(found.reject { |trip| kept.any? { |other| overlap?(trip, other) } })
    end

    def overlap?(trip, other)
      trip[:start_time] <= other.end_time && trip[:end_time] >= other.start_time
    end

    def rejected_logs
      TelemetryLog.from_pi.with_gps.where(timestamp: @day).order(:timestamp)
                  .reject { |log| GpsFilter.apply(log.data, at: log.timestamp) == log.data }
    end

    def trips_drawn_from(logs)
      times = logs.map(&:timestamp)
      TripLog.where(start_time: @day).order(:start_time).select do |trip|
        times.any? { |time| time.between?(trip.start_time, trip.end_time) }
      end
    end
  end
end
