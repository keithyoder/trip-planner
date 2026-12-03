# frozen_string_literal: true

require 'test_helper'

class DirectionsPresenterTest < ActiveSupport::TestCase
  include LandingTripHelpers

  FakeLine = Struct.new(:coordinates)
  FakeSequence = Struct.new(:start_time_sequence)
  FakeRoute = Struct.new(:route_sequence, :geom, :trip, :waypoints, :segments, :waypoint_start_id)

  setup do
    trip = trips(:one)
    trip.update_columns(start_on: Date.new(2027, 5, 19))
    ids = [1, 2].map { |seq| insert_waypoint(trip, 8000 + seq, at: [-67.8 + seq, -9.9]) }
    waypoints = Waypoint.where(id: ids).order(:sequence).to_a
    waypoints.zip(%w[America/Rio_Branco America/Porto_Velho]).each do |waypoint, zone|
      waypoint.define_singleton_method(:timezone) { zone }
    end
    # Five points; the border (Boundary lookup) is between the second and the third.
    line = FakeLine.new([[-67.8, -9.9, 0, 0], [-67.0, -9.9, 0, 3600], [-66.5, -9.9, 0, 7200],
                         [-66.0, -9.9, 0, 10_800], [-65.8, -9.9, 0, 14_400]])
    steps = [{ 'instruction' => 'a', 'distance' => 10_000, 'duration' => 3600, 'way_points' => [0, 1] },
             { 'instruction' => 'b', 'distance' => 10_000, 'duration' => 3600, 'way_points' => [1, 2] },
             { 'instruction' => 'c', 'distance' => 10_000, 'duration' => 7200, 'way_points' => [2, 4] }]
    segments = [{ 'steps' => steps, 'distance' => 30_000 }]
    @route = FakeRoute.new(FakeSequence.new(8.hours), line, trip, waypoints, segments, waypoints.first.id)
  end

  test 'step times switch clock once the leg is past the timezone border' do
    # Coordinates 0-1 are in Acre, 2 onward in Rondonia (so 10:00 on the Acre clock reads 11:00).
    original = Boundary.method(:timezone_at)
    Boundary.define_singleton_method(:timezone_at) do |lon, _lat|
      lon > -66.7 ? 'America/Porto_Velho' : 'America/Rio_Branco'
    end
    rows = DirectionsPresenter.new(@route).rows
    assert_equal %w[09:00 11:00 13:00], rows.first.steps.map(&:time)
    assert_equal '01:00 PM · Clock +1 h', rows.last.arrival_time
  ensure
    Boundary.define_singleton_method(:timezone_at, original)
  end
end
