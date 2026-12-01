# frozen_string_literal: true

require 'test_helper'

module Routes
  class SurfaceProfileTest < ActiveSupport::TestCase
    TYPES = SurfaceProfile::SURFACE_TYPES

    # A route whose summary has each given surface covering that many metres.
    def route_with(metres_by_type)
      total = metres_by_type.values.sum.to_f
      summary = metres_by_type.map do |type, metres|
        { 'value' => TYPES.fetch(type).to_f, 'distance' => metres.to_f, 'amount' => 100 * metres / total }
      end
      Route.new(surfaces: { 'summary' => summary })
    end

    # A route heading south, with a point every 0.01 degrees up to `last`.
    def route_along(last, values)
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      line = factory.line_string((0..last).map { |i| factory.point(-46.6, -23.0 - (i * 0.01)) })
      Route.new(surfaces: { 'values' => values }).tap { |route| route.define_singleton_method(:geom) { line } }
    end

    def shown(summaries)
      summaries.map { |s| [s.surface_type, s.distance.meters.value.round, s.percent.round] }
    end

    test 'adds up the surfaces that are the same road, longest first' do
      route = route_with(asphalt: 5_000, dirt: 1_000, paved: 3_000, concrete: 2_000, gravel: 4_000,
                         ground: 1_000, unpaved: 1_000, compacted_gravel: 500, fine_gravel: 500, sand: 2_000)

      assert_equal [[:paved, 10_000, 50], [:dirt, 8_000, 40], [:sand, 2_000, 10]], shown(route.surface_summary)
    end

    test 'shows every kind of stone paving as cobblestone' do
      route = route_with(cobblestone: 1_000, paving_stones: 2_000, sett: 1_000)

      assert_equal [[:cobblestone, 4_000, 100]], shown(route.surface_summary)
    end

    test 'keeps short pieces that add up to a significant surface' do
      route = route_with(asphalt: 20_000, gravel: 600, dirt: 600, sand: 600)

      assert_equal %i[paved dirt], route.significant_surfaces.map(&:surface_type)
    end

    test 'groups the stretches drawn along the route' do
      route = route_along(6, [[0, 3, TYPES[:concrete]], [3, 6, TYPES[:gravel]]])

      assert_equal %i[paved dirt], route.surface_segments.map(&:surface_type)
      assert_equal %i[paved unpaved], route.surface_segments.map(&:category)
    end

    test 'draws the line without holes where the surface changes' do
      # The second stretch meets the first; the third was stored one point late.
      route = route_along(6, [[0, 2, TYPES[:concrete]], [2, 4, TYPES[:gravel]], [5, 6, TYPES[:hiking]]])

      latitudes = route.surface_segments.map { |segment| segment.points.map { |lat, _| lat.round(2) } }

      assert_equal [[-23.0, -23.01, -23.02], [-23.02, -23.03, -23.04], [-23.04, -23.05, -23.06]], latitudes
    end

    test 'names each group in every language' do
      names = %i[en pt es].map do |locale|
        %i[paved dirt cobblestone].map { |type| SurfaceProfile.surface_name(type, locale: locale) }
      end

      assert_equal [%w[Paved Dirt Cobblestone], %w[Pavimentado Terra Calçamento],
                    %w[Pavimentado Ripio Empedrado]], names
    end

    test 'has a name for every surface it can show' do
      TYPES.each_value do |code|
        type = SurfaceProfile.surface_group(code)

        %i[en pt es].each do |locale|
          assert I18n.exists?("surface_types.#{type}", locale), "no #{locale} name for #{type}"
        end
      end
      assert_equal :unknown, SurfaceProfile.surface_group(999)
    end
  end
end
