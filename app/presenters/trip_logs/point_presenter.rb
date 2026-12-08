# frozen_string_literal: true

module TripLogs
  # One telemetry log as the popup on the trip log map shows it: the local time as a
  # title, then a label/value row for everything the log recorded. The usual fields
  # are named and put in the locale's units; anything else in the log (OBD readings,
  # new sensors, whatever the Pi or the phone starts sending) is listed as it came, so
  # the popup needs no change when a new field appears.
  class PointPresenter
    include LocalizedUnits

    # Shown in their own way, or not at all (position and device are folded into other rows).
    HANDLED = %w[gps_latitude gps_longitude gps_timestamp gps_speed gps_heading gps_altitude
                 barometric_altitude gps_accuracy gps_satellites ios_activity device
                 shtc3_temperature bmp581_temperature shtc3_humidity bmp581_pressure].freeze

    def initialize(log, zone:, locale: I18n.locale)
      @log = log
      @zone = zone
      @locale = locale
    end

    def as_json(*)
      { lat: data['gps_latitude'].to_f, lon: data['gps_longitude'].to_f, time: time, rows: rows }
    end

    private

    attr_reader :log, :zone, :locale

    def data
      log.data
    end

    def time
      log.timestamp.in_time_zone(zone).strftime('%Y-%m-%d %H:%M:%S %Z')
    end

    def rows
      [mode_row, speed_row, heading_row, altitude_row, accuracy_row, temperature_row, humidity_row,
       pressure_row, satellites_row, *other_rows].compact
    end

    def row(key, value)
      { label: I18n.t("trip_logs.point.#{key}", locale: locale), value: value } unless value.nil?
    end

    # The phone says how it is moving, and a log with no device is the Pi, which sits in
    # the car. The phone says "automotive" in a taxi and in our own car alike, so it is
    # only our car when the Pi was moving at the same time (as on the dashboard).
    def mode_row
      key = mode_key
      row(:mode, I18n.t("trip_logs.point.activities.#{key}", locale: locale, default: key)) if key
    end

    def mode_key
      activity = data['ios_activity']
      return ('driving' unless log.from_phone?) if activity.blank?
      return activity unless Dashboard::Situation::VEHICLE_MODES.include?(activity)

      Dashboard::Situation.for(log, moving_car_log) == :driving ? 'driving' : 'taxi'
    end

    # A Pi log within a minute of this one that shows the car moving, if there is one.
    def moving_car_log
      window = Dashboard::Situation::SAME_TIME_WINDOW
      TelemetryLog.from_pi.between(log.timestamp - window, log.timestamp + window)
                  .field_greater_than('gps_speed', Dashboard::Situation::CAR_MOVING_MPS).first
    end

    def speed_row
      row(:speed, localized(Units::Speed.new(data['gps_speed'].to_f), 1).to_s(units: true)) if data['gps_speed']
    end

    def heading_row
      row(:heading, "#{data['gps_heading'].to_f.round}°") if data['gps_heading']
    end

    # The barometric altitude is the better one when the Pi has calibrated it.
    def altitude_row
      metres = data['barometric_altitude'] || data['gps_altitude']
      return unless metres

      unit = I18n.t('units.elevation', locale: locale).to_sym
      row(:altitude, Units::Distance.new(metres.to_f).to_units(unit).round(0).to_s(units: true))
    end

    def accuracy_row
      row(:accuracy, "#{data['gps_accuracy'].to_f.round} m") if data['gps_accuracy']
    end

    def temperature_row
      celsius = data['shtc3_temperature'] || data['bmp581_temperature']
      return unless celsius

      row(:temperature, localized(Units::Temperature.new(celsius.to_f, units: :celsius), 1).to_s(units: true))
    end

    def humidity_row
      row(:humidity, "#{data['shtc3_humidity'].to_f.round}%") if data['shtc3_humidity']
    end

    def pressure_row
      row(:pressure, "#{data['bmp581_pressure'].to_f.round(1)} hPa") if data['bmp581_pressure']
    end

    def satellites_row
      row(:satellites, data['gps_satellites']) if data['gps_satellites']
    end

    # Everything not named above, as the log has it. Nulls (a sensor that reported
    # nothing) are left out.
    def other_rows
      data.except(*HANDLED).compact.map do |key, value|
        { label: key.humanize, value: value.is_a?(Float) ? value.round(2) : value }
      end
    end
  end
end
