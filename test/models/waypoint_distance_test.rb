# frozen_string_literal: true

require 'test_helper'

class WaypointDistanceTest < ActiveSupport::TestCase
  include LandingTripHelpers

  # Two days along a meridian, 100 -> 200 -> 300, sharing waypoint 200.
  setup do
    @trip = trips(:one)
    { 100 => -23.0, 150 => -23.5, 200 => -24.0, 300 => -25.0 }.each do |sequence, lat|
      insert_waypoint(@trip, sequence, at: [-46.6, lat])
    end
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    add_route(@trip, from_seq: 200, to_seq: 300, lat_from: -24.0, lat_to: -25.0)
  end

  test 'lists each waypoint once, including the one two days share' do
    assert_equal [100, 150, 200, 300], rows.map(&:sequence)
  end

  test 'gives the leg that arrives at each waypoint and the distance from the start' do
    # One degree of latitude here is about 111 km.
    assert_equal [0, 55, 55, 111], kilometres(:segment_distance)
    assert_equal [0, 55, 111, 222], kilometres(:trip_distance)
  end

  private

  # Without the fixtures' waypoints, which are on neither route.
  def rows
    @trip.waypoint_distances.where(sequence: 100..).order(:sequence).to_a
  end

  # The view stores metres.
  def kilometres(column)
    rows.map { |row| (row.read_attribute_before_type_cast(column).to_f / 1000).round }
  end
end
