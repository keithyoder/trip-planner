# frozen_string_literal: true

module TripLogs
  # Gives a trip saved before the detector kept vertex times (data['point_times']) the
  # same list. Every vertex of a trip's line is a telemetry log that was in the trip, in
  # time order, so each is looked for, in order, among the logs of the trip's hours:
  # the next log at the same coordinates. Logs the detector left out (stationary ones)
  # are skipped over. A vertex with no such log is an error: a guessed time would put
  # the wrong readings on the map.
  class PointTimes
    class Error < StandardError; end

    # The line's coordinates come back from the database rounded to 9 decimal digits, so
    # compare with a little room (1e-8 degrees is about a millimetre).
    TOLERANCE_DEGREES = 1e-8

    # @return [Array<Integer>] when each vertex was recorded, in microseconds since the epoch
    # @raise [Error] if a vertex cannot be placed on a log
    def self.for(trip_log)
      new(trip_log).times
    end

    # Saves the times on the trip, unless it already has them.
    def self.backfill!(trip_log)
      return false if trip_log.point_times

      trip_log.update!(data: trip_log.data.merge('point_times' => self.for(trip_log)))
      true
    end

    def initialize(trip_log)
      @trip_log = trip_log
    end

    def times
      logs = candidate_logs
      cursor = 0
      @trip_log.coordinates.each_with_index.map do |(lon, lat), index|
        cursor = next_at(logs, cursor, lat, lon)
        raise Error, "Vertex #{index} of trip log #{@trip_log.id} matches no telemetry log" unless cursor

        micros = (logs[cursor].timestamp.to_r * 1_000_000).to_i
        cursor += 1
        micros
      end
    end

    private

    def candidate_logs
      TelemetryLog.between(@trip_log.start_time, @trip_log.end_time).with_gps.order(:timestamp).to_a
    end

    # The index of the first log from `cursor` on that is at this place, or nil.
    def next_at(logs, cursor, lat, lon)
      (cursor...logs.size).find { |i| same_place?(logs[i], lat, lon) }
    end

    def same_place?(log, lat, lon)
      (log.data['gps_latitude'].to_f - lat).abs <= TOLERANCE_DEGREES &&
        (log.data['gps_longitude'].to_f - lon).abs <= TOLERANCE_DEGREES
    end
  end
end
