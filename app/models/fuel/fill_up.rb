# frozen_string_literal: true

module Fuel
  # One visit to the pump. Not tied to a trip or an expense, so it can be logged
  # in a few taps; where it happened can be read from the telemetry at filled_at.
  class FillUp < ApplicationRecord
    # Well over the car's tank, to let a jerrycan through while still catching a
    # slipped decimal point.
    MAX_LITRES = 100

    enum :fuel_type, { gasoline: 0, ethanol: 1 }, validate: true

    validates :filled_at, presence: true
    validates :litres, numericality: { greater_than: 0, less_than_or_equal_to: MAX_LITRES }
    validate :filled_at_not_in_future

    # The live view's gauge is cached for a few seconds.
    after_commit { Rails.cache.delete('fuel/gauge') }

    scope :recent, -> { order(filled_at: :desc) }

    # Phone keyboards in Brazil type a decimal comma.
    def litres=(value)
      super(value.is_a?(String) ? value.strip.tr(',', '.') : value)
    end

    private

    def filled_at_not_in_future
      # A few minutes of slack for a phone clock running ahead.
      errors.add(:filled_at, :in_future) if filled_at && filled_at > 5.minutes.from_now
    end
  end
end
