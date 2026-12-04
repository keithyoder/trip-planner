# frozen_string_literal: true

require 'test_helper'

class DirectionsPresenterTest < ActiveSupport::TestCase
  include LandingTripHelpers
  include LegHelpers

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
    # Requests in other tests leave their locale behind, and this one reads English.
    I18n.with_locale(:en) do
      rows = DirectionsPresenter.new(@route).rows
      assert_equal %w[09:00 11:00 13:00], rows.first.steps.map(&:time)
      assert_equal '01:00 PM · Clock +1 h', rows.last.arrival_time
    end
  ensure
    Boundary.define_singleton_method(:timezone_at, original)
  end

  test 'joins the directions on both sides of routing waypoints, in order' do
    waypoints = leg_waypoints([:overnight, 'driving-car'], [:routing, 'driving-car'], [:routing, 'driving-car'],
                              [:attraction, 'driving-car'], [:overnight, 'driving-car'])
    rows = rows_without_times(leg_route(waypoints, leg_segments(1000, 2000, 3000, 4000)))

    assert_equal(%w[wp0 wp3 wp4], rows.map { |row| row.waypoint.name })
    assert_equal(['go 1000', 'go 2000', 'go 3000', 'arrive 3000'], rows[0].steps.map(&:instruction))
    assert_equal(['go 4000', 'arrive 4000'], rows[1].steps.map(&:instruction))
    assert_empty rows[2].steps
  end

  private

  # The clock times need a dated, drawn route; these tests are only about which steps are listed.
  def rows_without_times(route)
    presenter = DirectionsPresenter.new(route)
    clock = Object.new
    def clock.call = {}
    def clock.step_time(*) = nil
    presenter.define_singleton_method(:times) { clock }
    presenter.define_singleton_method(:coordinates) { [[0, 0], [0, 0]] }
    presenter.rows
  end
end
