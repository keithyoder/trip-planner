# frozen_string_literal: true

require 'test_helper'

# The card at the top of the route page: distance and time, and the drive against daylight.
class RouteDaySummaryTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip = trips(:one)
    @trip.update_columns(start_on: Date.new(2027, 1, 30))
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    @route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })
    # Leaves at 08:00 and drives for an hour and a half. The line's own clock gives the total.
    @route.update_columns(start_time: '8 hours')
    Route.where(id: @route.id).update_all(
      "geom = ST_GeogFromText('SRID=4326;LINESTRING ZM(-46.6 -23.0 0 0, -46.6 -24.0 0 5400)')"
    )
    zone = Boundary.create!(name: 'tz', level: 2, osm_id: 9100, timezone: 'America/Sao_Paulo')
    @trip.waypoints.find_each do |waypoint|
      Waypoint.where(id: waypoint.id).update_all("lonlat = ST_GeogFromText('SRID=4326;POINT(-46.6 -23.5)')")
      waypoint.boundaries << zone
    end
  end

  test 'shows the drive and every solar event, leaving out what the day does not have' do
    calculate

    get trip_route_path(@trip, @route)

    assert_response :success
    assert_select '.day-summary', 1
    assert_select '.day-summary-parts li', 1
    assert_select '.day-summary-parts li.is-driving .day-summary-time', /1 h 30/
    # The whole line is one degree of latitude, about 111 km.
    assert_select '.day-summary-parts li.is-driving .day-summary-distance', '68.8 mi'
    assert_select '.day-summary-drive', /Leave 08:00\s*Arrive 09:30/
    assert_equal(%w[Dawn Sunrise Noon Sunset Dusk], css_select('.day-summary-events dt').map { |term| term.text.strip })
    times = css_select('.day-summary-events dd').map(&:text)
    assert_equal times.sort, times
    assert_select '.daybar-drive[style]', 1
    assert_select '.day-summary .translation_missing', 0
  end

  test 'splits the distance between the kinds of travel, with none for stops' do
    add_waypoint = insert_waypoint(@trip, 150, at: [-46.6, -23.5])
    Waypoint.find(add_waypoint).update_columns(profile: 'driving-car', delay: 600)
    Waypoint.find_by!(trip: @trip, sequence: 200).update_columns(profile: 'foot-hiking')
    Waypoint.find(add_waypoint).boundaries << Boundary.find_by!(osm_id: 9100)
    legs = [[100_000, 4000], [11_000, 1400]].map { |metres, seconds| { 'distance' => metres, 'duration' => seconds, 'steps' => [] } }
    @route.update_columns(segments: legs)

    get trip_route_path(@trip, @route)

    assert_response :success
    assert_select '.day-summary-parts li.is-hiking .day-summary-distance', '6.8 mi'
    assert_select '.day-summary-parts li.is-stopped .day-summary-time', 1
    assert_select '.day-summary-parts li.is-stopped .day-summary-distance', 0
  end

  test 'keeps every stretch of the bar inside it, even for a drive into the night' do
    calculate(seconds: 15 * 3600)

    get trip_route_path(@trip, @route)

    css_select('.daybar span').each do |stretch|
      left = stretch['style'][/left: ([\d.-]+)%/, 1].to_f
      width = stretch['style'][/width: ([\d.-]+)%/, 1].to_f
      assert left >= 0 && width >= 0 && left + width <= 100, stretch['style']
    end
  end

  test 'has no summary until the route is calculated' do
    get trip_route_path(@trip, @route)

    assert_response :success
    assert_select '.day-summary', 0
  end

  private

  def calculate(seconds: 5400)
    @route.update_columns(segments: [{ 'distance' => 111_000, 'duration' => seconds, 'steps' => [] }])
  end
end
