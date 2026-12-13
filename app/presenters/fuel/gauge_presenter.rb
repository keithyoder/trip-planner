# frozen_string_literal: true

module Fuel
  # A Gauge::Reading in the viewer's units, ready for the widget.
  class GaugePresenter
    include LocalizedUnits

    LOW = 0.25
    VERY_LOW = 0.12

    def initialize(reading, locale: I18n.locale)
      @reading = reading
      @locale = locale
    end

    delegate :fraction, :live?, :as_of, to: :reading

    # :unknown until a full tank is logged.
    def level
      return :unknown unless fraction
      return :very_low if fraction < VERY_LOW

      fraction < LOW ? :low : :normal
    end

    def litres
      return '—' unless reading.litres

      unit = Units::Volume.default_unit_for_locale(locale)
      value = Units::Volume.new(reading.litres).to_units(unit).value.to_f
      unit == :liters ? "≈ #{value.round} L" : "≈ #{value.round(1)} gal"
    end

    def range
      reading.range_km && distance(reading.range_km)
    end

    def km_since_fill
      reading.km_since_fill ? distance(reading.km_since_fill, unit: false) : '—'
    end

    def recent_consumption
      return '—' unless reading.recent_l_per_100km

      localized(Units::FuelConsumption.new(reading.recent_l_per_100km), 1).value.to_f.round(1).to_s
    end

    def consumption_unit
      Units::FuelConsumption::UNITS[Units::FuelConsumption.default_unit_for_locale(locale)]
    end

    def distance_unit
      Units::Distance::UNITS[Units::Distance.default_unit_for_locale(locale)]
    end

    def recent_distance
      distance(Gauge::RECENT_METRES / 1000.0)
    end

    private

    attr_reader :reading, :locale

    def distance(kilometres, unit: true)
      value = localized(Units::Distance.new(kilometres * 1000.0), 0).value.round.to_i
      unit ? "#{value} #{distance_unit}" : value.to_s
    end
  end
end
