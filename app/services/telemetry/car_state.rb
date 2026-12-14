# frozen_string_literal: true

module Telemetry
  # What one of the Pi's logs says the car is doing: :moving, :idling (engine on),
  # :parked (engine off), or nil when it can't tell. With the ignition off the OBD
  # adapter still reports the battery but no revs; when it says nothing at all we
  # don't know whether the engine is off, and don't guess.
  class CarState
    # The car moving with its engine off for this long is being carried. Shorter
    # spells happen in a garage, where reflections move a parked car, and while the
    # reader is slow to report revs.
    FERRY_AFTER = 3.minutes

    def self.carried?(data)
      data['gps_speed'].to_f > Dashboard::Situation::CAR_MOVING_MPS && !data['obd_rpm'].to_f.positive? &&
        (data['obd_battery_voltage'].present? || data['obd_rpm'].present?)
    end

    def self.of(data)
      return :moving if data['gps_speed'].to_f > Dashboard::Situation::CAR_MOVING_MPS
      return :idling if data['obd_rpm'].to_f.positive?

      :parked if data['obd_battery_voltage'].present? || data['obd_rpm'].present?
    end
  end
end
