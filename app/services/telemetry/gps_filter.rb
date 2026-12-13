# frozen_string_literal: true

module Telemetry
  # Takes the position out of a Pi log when the GPS can't be believed, keeping
  # everything else in it. A car parked under a roof still gets a "fix" from
  # reflected signals: one hour in a parking garage drew a 476 km trip at
  # 794 km/h. The rejected values are kept under "gps_rejected", not thrown away.
  module GpsFilter
    KEYS = %w[gps_latitude gps_longitude gps_altitude gps_speed gps_climb gps_heading].freeze

    # With the engine off the car is parked (or carried, on a ferry's open deck),
    # and a real view of the sky gives 18 to 25 satellites; the garage gave a
    # median of 9. With the engine running fewer are trusted: the car is driving,
    # and older logs report 0 satellites on positions that were right.
    MIN_SATELLITES_ENGINE_OFF = 15
    # "Engine off" means the OBD reader is answering and reports no RPM: with the
    # ignition off it still reads the battery, though not in every log. A dead or
    # unplugged reader says nothing at all, and must not get positions rejected.
    READER_HEARD_WITHIN = 2.minutes

    MAX_METRES_PER_SECOND = 60
    ALTITUDE_METRES = (-100.0..6500.0)

    class << self
      # @param data [Hash] a log's data, with string keys
      # @param at [Time] when the log was recorded
      # @return [Hash] the same data, or a copy with the position moved aside
      def apply(data, at:)
        return data unless data['gps_latitude'] && from_pi?(data) && untrusted?(data, at)

        data.except(*KEYS).merge('gps_rejected' => data.slice(*KEYS))
      end

      private

      def untrusted?(data, at)
        impossible?(data) || (weak_without_engine?(data) && reader_answering?(data, at))
      end

      def from_pi?(data)
        data['device'].blank? || data['device'] == 'pi'
      end

      def impossible?(data)
        data['gps_speed'].to_f > MAX_METRES_PER_SECOND ||
          (data['gps_altitude'].present? && !ALTITUDE_METRES.cover?(data['gps_altitude'].to_f))
      end

      def weak_without_engine?(data)
        satellites = data['gps_satellites']
        !satellites.nil? && satellites.to_i < MIN_SATELLITES_ENGINE_OFF && !data['obd_rpm'].to_f.positive?
      end

      def reader_answering?(data, at)
        data['obd_battery_voltage'].present? || data['obd_rpm'].present? ||
          TelemetryLog.from_pi.where(timestamp: (at - READER_HEARD_WITHIN)..at)
                      .where("data->>'obd_battery_voltage' IS NOT NULL OR data->>'obd_rpm' IS NOT NULL").exists?
      end
    end
  end
end
