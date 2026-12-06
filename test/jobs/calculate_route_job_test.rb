# frozen_string_literal: true

require 'test_helper'

class CalculateRouteJobTest < ActiveJob::TestCase
  include LandingTripHelpers
  include FakeOrsHelpers

  # A drive from waypoint 100 to 200, then a walk to 300.
  setup do
    @trip = trips(:one)
    { 100 => -23.0, 200 => -23.2, 300 => -23.3 }.each do |sequence, lat|
      insert_waypoint(@trip, sequence, at: [-46.6, lat])
    end
    add_route(@trip, from_seq: 100, to_seq: 300, lat_from: -23.0, lat_to: -23.3)
    @trip.waypoints.where(sequence: 100..200).update_all(profile: 'driving-car')
    @trip.waypoints.where(sequence: 300).update_all(profile: 'foot-hiking')
    @route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })
  end

  test 'stores every point the directions supplied, with their elevation' do
    client = directions

    with_ors(client) { CalculateRouteJob.perform_now(@route.id) }

    route = Route.find(@route.id)
    assert_equal([5, 4, 3, 2, 1], route.geom.points.map { |point| point.z.round })
    assert_equal([[0, 2], [2, 4]], route.segments.map { |leg| leg['steps'].first['way_points'] })
    # The walking stretch starts where the drive ends, leaving no hole between them.
    assert_equal([[2, 4]], route.surfaces['values'].map { |from, to, _| [from, to] })
    # No second request that could bring back a different line.
    assert_empty client.paths.grep(/elevation/)
  end

  test 'draws boat legs itself and counts them as time on the water' do
    @trip.waypoints.where(sequence: 300).update_all(profile: 'boat')
    client = directions

    with_ors(client) { CalculateRouteJob.perform_now(@route.id) }

    route = Route.find(@route.id)
    assert_equal(1, client.paths.size)
    assert_equal([5, 4, 3, 0], route.geom.points.map { |point| point.z.round })
    assert_equal(2, route.segments.size)
    boat = route.segments.last['distance']
    assert_in_delta(boat, route.leg_distance_for(&:water_crossing?), 0.1)
  end

  private

  def directions
    legs = {
      'driving-car' => [[-46.6, -23.0, 5], [-46.6, -23.1, 4], [-46.6, -23.2, 3]],
      'foot-hiking' => [[-46.6, -23.2, 3], [-46.6, -23.25, 2], [-46.6, -23.3, 1]]
    }
    FakeOrsHelpers::Client.new do |path, _|
      points = legs.fetch(path[%r{directions/([^/]+)}, 1])
      step = { distance: 100.0, duration: 60.0, way_points: [0, 2], instruction: 'Go' }
      { features: [{ geometry: { coordinates: points },
                     properties: { segments: [{ distance: 100.0, duration: 60.0, steps: [step] }], extras: {} } }] }
    end
  end
end
