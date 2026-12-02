# frozen_string_literal: true

require 'test_helper'

module Renderer
  module Map
    class InsetTest < ActiveSupport::TestCase
      Place = Struct.new(:lonlat)
      Point = Struct.new(:x, :y)

      def place(lon, lat) = Place.new(Point.new(lon, lat))

      def dimensions(*places) = Inset.new(nil, nil).send(:inset_dimensions, places)

      # ~1 degree of latitude is 111 km, so 0.0003 degrees is about 33 m.
      test 'places far apart keep the normal scale and size limit' do
        width, height = dimensions(place(-72.5, -13.15), place(-72.49, -13.14))

        assert_operator width, :<=, Inset::INSET_MAX_SIZE
        assert_operator height, :<=, Inset::INSET_MAX_SIZE
      end

      test 'places a few dozen metres apart get a bigger box than the normal limit allows' do
        crowded = [place(-72.5450, -13.1650), place(-72.5453, -13.1650), place(-72.5450, -13.1653),
                   place(-72.5440, -13.1640), place(-72.5465, -13.1660)]

        width, height = dimensions(*crowded)

        assert_operator [width, height].max, :>, Inset::INSET_MAX_SIZE
        assert_operator [width, height].max, :<=, Inset::INSET_CROWDED_MAX_SIZE
      end

      test 'the same place listed twice does not count as crowding' do
        twins = [place(-72.5, -13.15), place(-72.5, -13.15), place(-72.49, -13.14)]

        assert_nil Inset.new(nil, nil).send(:closest_pair_meters, twins.first(2))
        assert_operator dimensions(*twins).max, :<=, Inset::INSET_MAX_SIZE
      end
    end
  end
end
