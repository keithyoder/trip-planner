# frozen_string_literal: true

module Stops
  # Finds the stops of one calendar day: the gap between one TripLog's end and the
  # next TripLog's start is where we stopped. A stop is keyed by its start_time (the
  # end of the preceding TripLog), so re-running detection never duplicates a stop.
  class Detector
    def initialize(trip = nil)
      @trip = trip
    end

    def detect_for_date(date)
      trip_logs = scoped_trip_logs(date)
      return [] if trip_logs.size < 2

      trip_logs.each_cons(2).filter_map { |prev_log, next_log| find_or_create_stop(prev_log, next_log) }
    end

    # Re-runs detection for a date. Matches existing Stops by start_time
    # (stable -- it's set from the end of the preceding TripLog, which
    # doesn't move when new TripLogs get added later in the same gap).
    # Updates end_time if it's changed, since inserting a new TripLog
    # into what used to be one long gap shortens it. Preserves
    # name/stop_type/notes. Never deletes.
    def redetect_for_date(date)
      result = { updated: [], created: [] }

      scoped_trip_logs(date).each_cons(2) do |prev_log, next_log|
        existing = Stop.find_by(trip_id: trip&.id, start_time: prev_log.end_time)

        if existing
          result[:updated] << existing if refresh_end_time(existing, next_log)
        elsif (stop = build_stop(prev_log, next_log))
          result[:created] << stop
        end
      end

      result
    end

    private

    attr_reader :trip

    # `date` is a calendar day where we were, not in UTC: an evening drive in Recife
    # (UTC-3) is that day even though it is already tomorrow in UTC. on_date reads
    # Time.zone, so build and load the scope inside that day's zone.
    def scoped_trip_logs(date)
      scope = trip ? TripLog.where(trip_id: trip.id) : TripLog.where(trip_id: nil)
      Time.use_zone(TelemetryLog.timezone_on(date)) { scope.on_date(date).order(:start_time).to_a }
    end

    # @return [Boolean] whether the stop's end moved
    def refresh_end_time(stop, next_log)
      return false if stop.end_time == next_log.start_time

      stop.update!(end_time: next_log.start_time)
      true
    end

    def find_or_create_stop(prev_log, next_log)
      Stop.find_by(trip_id: trip&.id, start_time: prev_log.end_time) || build_stop(prev_log, next_log)
    end

    def build_stop(prev_log, next_log)
      location = prev_log.end_location || next_log.start_location
      return nil unless location

      Stop.create!(trip_id: trip&.id, start_time: prev_log.end_time, end_time: next_log.start_time,
                   geom: stop_point(location))
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.warn("[Stops::Detector] failed to create stop: #{e.message}")
      nil
    end

    def stop_point(location)
      RGeo::Geographic.spherical_factory(srid: 4326).point(location[:lon], location[:lat])
    end
  end
end
