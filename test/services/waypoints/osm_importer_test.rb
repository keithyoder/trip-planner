# frozen_string_literal: true

require 'test_helper'

module Waypoints
  class OsmImporterTest < ActiveSupport::TestCase
    # Minitest 6 has no #stub: replace a singleton method for the block, then put it back.
    def replacing(target, method_name, replacement)
      original = target.method(method_name)
      target.define_singleton_method(method_name, &replacement)
      yield
    ensure
      target.define_singleton_method(method_name, original)
    end

    test 'poi_type_for reads the tags' do
      assert_equal :fuel, OsmImporter.poi_type_for('amenity' => 'fuel')
      assert_equal :accommodation, OsmImporter.poi_type_for('tourism' => 'hostel')
      assert_equal :restaurant, OsmImporter.poi_type_for('amenity' => 'cafe')
      assert_equal :tourism, OsmImporter.poi_type_for('historic' => 'ruins')
      assert_nil OsmImporter.poi_type_for('highway' => 'bus_stop')
    end

    test 'import_node refuses a type it cannot tell, naming the options' do
      element = { 'type' => 'node', 'id' => 1, 'lat' => -13.2, 'lon' => -72.2, 'tags' => { 'highway' => 'bus_stop' } }
      replacing(OsmImporter, :fetch_element, ->(*) { element }) do
        error = assert_raises(ArgumentError) { OsmImporter.import_node(1, Trip.first.id, 10) }
        assert_match(/pass poi_type/, error.message)
      end
    end

    test 'fetch_element raises when OpenStreetMap has no such element' do
      client = Object.new
      def client.query(_overpass_ql) = { 'elements' => [] }
      replacing(Overpass::Client, :new, ->(*) { client }) do
        error = assert_raises(ArgumentError) { OsmImporter.fetch_element('node', 99) }
        assert_match(/no node 99/, error.message)
      end
    end

    test 'import_node stores the POI and creates the waypoint' do
      element = { 'type' => 'node', 'id' => 4242, 'lat' => -13.2, 'lon' => -72.2,
                  'tags' => { 'amenity' => 'fuel', 'name' => 'Grifo Test' } }
      trip = Trip.first
      sequence = (trip.waypoints.maximum(:sequence) || 0) + 1000

      replacing(OsmImporter, :fetch_element, ->(*) { element }) do
        waypoint = OsmImporter.import_node(4242, trip.id, sequence)

        assert waypoint.persisted?
        assert_equal 'Grifo Test', waypoint.name
        assert_equal 'gas_station', waypoint.waypoint_type
        assert OsmPoi.exists?(osm_id: 'node_4242')
      end
    end
  end
end
