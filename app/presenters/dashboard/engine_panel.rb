# frozen_string_literal: true

module Dashboard
  # The side bar's engine readings, from the Pi's latest log with the engine
  # running. The log being shown may be a phone's, which knows nothing of the
  # engine, so the Pi is asked directly.
  class EnginePanel
    include LocalizedUnits

    # The car's OBD reader shows about a volt less than the battery really has
    # (12.5 V while a charger on the lighter socket reads 13.5 V).
    BATTERY_OFFSET = 1.0
    # With the engine running, less than this means the alternator isn't charging.
    BATTERY_LOW = 13.0
    COOLANT_HOT = 100
    COOLANT_VERY_HOT = 108

    def initialize(at:, locale: I18n.locale)
      @at = at
      @locale = locale
    end

    # @return [Hash, nil] nil when the engine is off, or when `at` is too long ago
    #   for its readings to be what the engine is doing now
    def as_json(*)
      return unless log

      { coolant: coolant, battery: battery, rpm: whole('obd_rpm'), load: whole('obd_engine_load') }
    end

    private

    attr_reader :at, :locale

    def log
      return @log if defined?(@log)

      @log = (running_log if at > TelemetryLog::ENGINE_WINDOW.ago - 1.minute)
    end

    def running_log
      TelemetryLog.from_pi.where(timestamp: (at - TelemetryLog::ENGINE_WINDOW)..at)
                  .where("(data->>'obd_rpm')::float > 0").order(timestamp: :desc).first
    end

    def whole(key)
      log.data[key]&.to_f&.round
    end

    def coolant
      celsius = log.data['obd_coolant_temp']&.to_f
      return unless celsius

      shown = localized(Units::Temperature.new(celsius, units: :celsius), 0)
      { value: shown.value.to_i, unit: Units::Temperature::UNITS[shown.units], level: coolant_level(celsius) }
    end

    def coolant_level(celsius)
      return :very_hot if celsius >= COOLANT_VERY_HOT

      celsius >= COOLANT_HOT ? :hot : :normal
    end

    def battery
      volts = log.data['obd_battery_voltage']&.to_f
      return unless volts

      corrected = (volts + BATTERY_OFFSET).round(1)
      { value: corrected, low: corrected < BATTERY_LOW }
    end
  end
end
