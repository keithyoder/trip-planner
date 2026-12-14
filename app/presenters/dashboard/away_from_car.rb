# frozen_string_literal: true

module Dashboard
  # Whether we have left the car on foot, and where each of us is. The Pi goes on
  # reporting from the parked car while the phone walks off, so the live view has to
  # tell the two apart: the phone is us, the Pi is only where the car is.
  #
  # We are away from a phone's last on-foot log until the car moves or starts.
  class AwayFromCar
    # A walk older than this says nothing about where we are now.
    MEMORY = 2.hours

    def initialize(at:)
      @at = at
    end

    def away?
      walker.present? && !car_used_since_walker?
    end

    # @return [TelemetryLog, nil] the last place the phone had us on foot
    def walker
      return @walker if defined?(@walker)

      @walker = TelemetryLog.from_phone.with_gps.where(timestamp: (at - MEMORY)..at)
                            .where("data->>'ios_activity' IN (?)", Situation::FOOT_MODES)
                            .order(timestamp: :desc).first
    end

    # @return [Hash, nil] where the car is, while we are away from it
    def car_position
      return unless away?

      log = TelemetryLog.from_pi.with_gps.where(timestamp: ..at).order(timestamp: :desc).first
      log && { lat: log.data['gps_latitude'].to_f, lon: log.data['gps_longitude'].to_f }
    end

    private

    attr_reader :at

    def car_used_since_walker?
      TelemetryLog.from_pi.where(timestamp: walker.timestamp..at)
                  .where("(data->>'gps_speed')::float > ? OR (data->>'obd_rpm')::float > 0", Situation::CAR_MOVING_MPS)
                  .exists?
    end
  end
end
