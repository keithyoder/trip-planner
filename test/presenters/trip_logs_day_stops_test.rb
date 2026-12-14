# frozen_string_literal: true

require 'test_helper'

class TripLogsDayStopsTest < ActiveSupport::TestCase
  Trip = Struct.new(:start_time, :end_time, :display_coordinates)

  HOME = [-34.9000, -8.0500].freeze
  SHOP = [-34.9100, -8.0600].freeze

  def at(clock) = Time.zone.parse("2026-12-13 #{clock}")

  def trip(from, to, ends_at) = Trip.new(at(from), at(to), [[-34.95, -8.0], ends_at])

  # English said outright: other tests can leave the process in another language.
  def pins(trips, stops = [])
    I18n.with_locale(:en) { TripLogs::DayStops.new(trips, stops).as_json }
  end

  test 'the gap between two trips is a stop where the first one ended' do
    pin = pins([trip('09:00', '09:13', SHOP), trip('09:48', '10:00', HOME)]).sole

    assert_equal [-8.06, -34.91, '1'], pin.values_at(:lat, :lon, :label)
    assert_equal %w[09:13 09:48 35m], pin[:visits].sole[:rows].pluck(:value)
    assert_nil pin[:visits].sole[:edit_url]
  end

  test 'visits to the same place share a pin' do
    trips = [trip('08:00', '08:10', SHOP), trip('08:30', '08:40', HOME),
             trip('09:00', '09:10', SHOP), trip('11:00', '11:10', HOME)]

    assert_equal(['1, 3', '2'], pins(trips).pluck(:label))
  end

  test 'a saved stop adds its name, type and edit link to the gap it falls in' do
    stop = Stop.new(id: 7, name: 'Posto Shell', stop_type: :gas_station, start_time: at('09:13'), end_time: at('09:48'))
    pin = pins([trip('09:00', '09:13', SHOP), trip('09:48', '10:00', HOME)], [stop]).sole

    assert_equal 'gas_station', pin[:stop_type]
    assert_equal 'Stop 1: Posto Shell', pin[:visits].sole[:title]
    assert_equal '/stops/7/edit', pin[:visits].sole[:edit_url]
  end

  test 'parking we walked from has no number, and the visit inside it does' do
    point = ->(at) { RGeo::Geographic.spherical_factory(srid: 4326).point(*at) }
    parked = Stop.new(id: 1, stop_type: :parking, geom: point.call(SHOP),
                      start_time: at('09:13'), end_time: at('10:30'))
    visit = Stop.new(id: 2, stop_type: :routing, on_foot: true, geom: point.call(HOME),
                     start_time: at('09:25'), end_time: at('10:10'))
    result = pins([trip('09:00', '09:13', SHOP), trip('10:30', '10:45', HOME)], [parked, visit])

    assert_equal([['', 'parking'], ['1', nil]], result.map { |pin| pin.values_at(:label, :stop_type) })
    assert_equal(['Parking', 'Stop 1'], result.map { |pin| pin[:visits].sole[:title] })
  end

  test 'a stop we are still at has no end' do
    stop = Stop.new(id: 7, stop_type: :routing, start_time: at('09:13'),
                    geom: RGeo::Geographic.spherical_factory(srid: 4326).point(*SHOP))
    visit = pins([trip('09:00', '09:13', SHOP)], [stop]).sole[:visits].sole

    assert_equal ['09:13', 'Still here'], visit[:rows].pluck(:value)
  end

  test 'a day with one trip has no stops' do
    assert_empty pins([trip('09:00', '09:13', SHOP)])
  end
end
