# frozen_string_literal: true

require 'test_helper'

module Trips
  class FuelCalculatorTest < ActiveSupport::TestCase
    include LandingTripHelpers

    # Waypoints are inserted directly: Waypoint and Route callbacks queue routing work.
    def insert(trip, sequence, profile:, type: nil)
      Waypoint.insert_all([{ trip_id: trip.id, name: "wp#{sequence}", sequence: sequence, profile: profile,
                             waypoint_type: type, lonlat: "POINT(-46.6 #{-23.0 - (sequence * 0.01)})",
                             created_at: Time.current, updated_at: Time.current }]).first['id']
    end

    test 'fuel counts only the legs driven by car, not train, walking or ferry' do
      trip = Trip.create!(name: 'fuel test', start_on: Date.new(2027, 4, 1), fuel_consumption_l_per_100km: 10)
      ids = [insert(trip, 1, profile: 'driving-car'),
             insert(trip, 2, profile: 'driving-car', type: Waypoint.waypoint_types[:gas_station]),
             insert(trip, 3, profile: 'transit'),
             insert(trip, 4, profile: 'foot-hiking'),
             insert(trip, 5, profile: 'driving-car', type: Waypoint.waypoint_types[:ferry_disembarkment]),
             insert(trip, 6, profile: 'driving-car', type: Waypoint.waypoint_types[:gas_station])]
      # Legs: 100 km car, 50 km train, 5 km walk, 20 km ferry, 100 km car.
      segments = [100_000, 50_000, 5_000, 20_000, 100_000].map do |metres|
        { 'distance' => metres, 'duration' => 1, 'steps' => [] }
      end
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        INSERT INTO routes (waypoint_start_id, waypoint_end_id, trip_id, segments, geom, created_at, updated_at)
        VALUES (#{ids.first}, #{ids.last}, #{trip.id}, '#{segments.to_json}'::jsonb,
          ST_GeogFromText('SRID=4326;LINESTRING ZM(-46.6 -23 0 0, -46.6 -24 0 1)'), now(), now())
      SQL

      FuelCalculator.new(trip).calculate

      assert_equal 10.0, Waypoint.find(ids[1]).toll.to_f # 100 km driven
      assert_equal 10.0, Waypoint.find(ids[5]).toll.to_f # another 100 km, not 275
    end

    test 'a route without segments counts as zero km' do
      trip = Trip.create!(name: 'fuel test', start_on: Date.new(2027, 4, 1), fuel_consumption_l_per_100km: 10)
      ids = [insert(trip, 1, profile: 'driving-car'),
             insert(trip, 2, profile: 'driving-car', type: Waypoint.waypoint_types[:gas_station])]
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        INSERT INTO routes (waypoint_start_id, waypoint_end_id, trip_id, geom, created_at, updated_at)
        VALUES (#{ids.first}, #{ids.last}, #{trip.id},
          ST_GeogFromText('SRID=4326;LINESTRING ZM(-46.6 -23 0 0, -46.6 -24 0 1)'), now(), now())
      SQL

      FuelCalculator.new(trip).calculate

      assert_equal 0.0, Waypoint.find(ids.last).toll.to_f
    end

    test 'a route edited since it was calculated counts as zero km instead of misaligning legs' do
      trip = Trip.create!(name: 'fuel test', start_on: Date.new(2027, 4, 1), fuel_consumption_l_per_100km: 10)
      ids = [insert(trip, 1, profile: 'driving-car'),
             insert(trip, 2, profile: 'driving-car', type: Waypoint.waypoint_types[:gas_station]),
             insert(trip, 3, profile: 'driving-car')]
      # One segment for two legs: a waypoint was added after the route was calculated.
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        INSERT INTO routes (waypoint_start_id, waypoint_end_id, trip_id, segments, geom, created_at, updated_at)
        VALUES (#{ids.first}, #{ids.last}, #{trip.id}, '[{"distance": 100000, "duration": 1, "steps": []}]'::jsonb,
          ST_GeogFromText('SRID=4326;LINESTRING ZM(-46.6 -23 0 0, -46.6 -24 0 1)'), now(), now())
      SQL

      FuelCalculator.new(trip).calculate

      assert_equal 0.0, Waypoint.find(ids[1]).toll.to_f
    end

    test 'a gas stop on no route raises instead of counting zero' do
      trip = Trip.create!(name: 'fuel test', start_on: Date.new(2027, 4, 1), fuel_consumption_l_per_100km: 10)
      insert(trip, 1, profile: 'driving-car', type: Waypoint.waypoint_types[:gas_station])

      error = assert_raises(RuntimeError) { FuelCalculator.new(trip).calculate }
      assert_match(/not on any calculated route/, error.message)
    end
  end
end
