# frozen_string_literal: true

require 'test_helper'

module Routing
  class ElevationTest < ActiveSupport::TestCase
    include FakeOrsHelpers

    # Four points with no elevation yet, and a fourth value to be left alone.
    LINE = [[-38.50, -13.00, 0, 0], [-38.51, -13.00, 0, 10], [-38.52, -13.00, 0, 20], [-38.53, -13.00, 0, 30]].freeze

    test 'keeps every point, repeating the last elevation where the service left one out' do
      filled = Elevation.new(client: answering(0 => 12, 2 => 3)).fill(LINE)

      assert_equal [[-38.50, -13.00, 12, 0], [-38.51, -13.00, 12, 10], [-38.52, -13.00, 3, 20],
                    [-38.53, -13.00, 3, 30]], filled
    end

    test 'gives points before the first answer that first elevation' do
      filled = Elevation.new(client: answering(2 => 7, 3 => 8)).fill(LINE)

      assert_equal([7, 7, 7, 8], filled.map { |point| point[2] })
    end

    test 'raises rather than saving a line with no elevation at all' do
      assert_raises(RuntimeError) { Elevation.new(client: answering({})).fill(LINE) }
    end

    test 'splits a long line into requests of at least two points within the limit' do
      long = Array.new((Elevation::POINT_LIMIT * 2) + 1) { |i| [(i / 10_000.0).round(5), 0.0] }
      sizes = []
      client = FakeOrsHelpers::Client.new do |_, body|
        points = body[:geometry]['coordinates']
        sizes << points.size
        { geometry: { coordinates: points.map { |lon, lat| [lon, lat, 5] } } }
      end

      filled = Elevation.new(client: client).fill(long)

      assert_equal long.size, filled.size
      assert(filled.all? { |point| point[2] == 5 })
      assert(sizes.all? { |size| size.between?(2, Elevation::POINT_LIMIT) }, sizes.inspect)
    end

    private

    # Replies with only the given points: { position in LINE => elevation }.
    def answering(elevations)
      points = elevations.map { |index, metres| [*LINE[index].first(2), metres] }
      FakeOrsHelpers::Client.new { { geometry: { coordinates: points } } }
    end
  end
end
