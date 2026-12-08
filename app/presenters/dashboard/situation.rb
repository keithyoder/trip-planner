# frozen_string_literal: true

module Dashboard
  # How a person is travelling, from one phone log and the car's Pi log nearest
  # in time. The phone says "automotive" in both a taxi and our own car, so the
  # Pi is the tiebreaker: a car that is moving at the same moment means we are
  # in it, otherwise the phone is in somebody else's vehicle.
  #
  # There is deliberately no distance check. If the Pi dies mid-drive the phone
  # reads as a taxi until it comes back, which is accepted over guessing from
  # positions.
  class Situation
    VEHICLE_MODES = %w[automotive driving].freeze
    FOOT_MODES = %w[walking running cycling].freeze

    # Below this the Pi's GPS speed is noise from a parked car (m/s, ~3.6 km/h).
    CAR_MOVING_MPS = 1.0

    # Pi logs arrive about once a second but the phone's are sparse, so a Pi log
    # this close to the phone's counts as "at the same time".
    SAME_TIME_WINDOW = 1.minute

    # @param phone_log [TelemetryLog, nil] carries data['ios_activity']
    # @param car_log [TelemetryLog, nil] the Pi log nearest in time, if any
    # @return [Symbol, nil] :driving, :taxi, :on_foot, or nil when the phone says
    #   nothing about movement (stationary, unknown, no activity)
    def self.for(phone_log, car_log)
      new(phone_log, car_log).call
    end

    def initialize(phone_log, car_log)
      @phone_log = phone_log
      @car_log = car_log
    end

    def call
      mode = phone_log&.data&.dig('ios_activity')

      if VEHICLE_MODES.include?(mode)
        car_moving_with_phone? ? :driving : :taxi
      elsif FOOT_MODES.include?(mode)
        :on_foot
      end
    end

    private

    attr_reader :phone_log, :car_log

    def car_moving_with_phone?
      return false unless car_log

      (phone_log.timestamp - car_log.timestamp).abs <= SAME_TIME_WINDOW &&
        car_log.data['gps_speed'].to_f > CAR_MOVING_MPS
    end
  end
end
