# app/services/waypoints/osm_importer.rb
module Waypoints
  class OsmImporter
    def self.import(osm_poi_id, trip_id, sequence)
      new(osm_poi_id, trip_id, sequence).import
    end

    # Tag => poi_type, checked in order, for importing a node that was not found by a category search.
    TAG_TYPES = [
      [%w[amenity fuel], :fuel],
      [%w[barrier toll_booth], :toll],
      [%w[barrier border_control], :border_crossing],
      [%w[amenity ferry_terminal], :ferry],
      [%w[amenity parking], :parking],
      [%w[amenity bank], :bank],
      [%w[leisure park], :park]
    ].freeze
    TAG_PATTERNS = [
      [%w[amenity restaurant|fast_food|pub|ice_cream|cafe], :restaurant],
      [%w[tourism hotel|hostel|motel|guest_house|apartment|chalet|camp_site|caravan_site], :accommodation],
      [%w[shop laundry|dry_cleaning], :laundry],
      [%w[place city|town|village|hamlet], :place]
    ].freeze

    # Imports one OSM element by id: fetches it from Overpass, stores it as an OsmPoi (so the
    # waypoint keeps its link, as with the Overpass page) and creates the waypoint.
    #
    # The waypoint type comes from the element's tags; pass poi_type: when they don't say
    # (or to override), and name: when the element has none.
    #
    # @param osm_id [Integer] the number from openstreetmap.org/node/NUMBER
    # @param sequence [Integer] where it goes; moved to a free slot, like the Overpass page does
    # @return [Waypoint]
    # @raise [ArgumentError] when the element doesn't exist, or its type can't be told
    def self.import_node(osm_id, trip_id, sequence, poi_type: nil, name: nil, type: 'node')
      element = fetch_element(type, osm_id)
      poi_type = (poi_type || poi_type_for(element['tags'] || {}))&.to_sym
      unless OsmPoi.poi_types.key?(poi_type.to_s)
        raise ArgumentError, "#{type}/#{osm_id}: can't tell what it is from its tags " \
                             "(#{(element['tags'] || {}).slice('amenity', 'tourism', 'barrier', 'place').inspect}); " \
                             "pass poi_type: one of #{OsmPoi.poi_types.keys.join(', ')}"
      end

      element['tags'] = (element['tags'] || {}).merge('name' => name) if name
      poi = OsmPoiImporter.import_from_overpass(element, poi_type)
      waypoint = import(poi.osm_id, trip_id, sequence)
      raise ArgumentError, "#{type}/#{osm_id}: the waypoint wasn't created" unless waypoint&.persisted?

      waypoint
    end

    def self.fetch_element(type, osm_id)
      unless %w[node way relation].include?(type)
        raise ArgumentError, "type must be node, way or relation, got #{type.inspect}"
      end

      data = Overpass::Client.new.query("[out:json];#{type}(#{Integer(osm_id)});out center tags;")
      data['elements']&.first || raise(ArgumentError, "OpenStreetMap has no #{type} #{osm_id}")
    end

    def self.poi_type_for(tags)
      match = TAG_TYPES.find { |(key, value), _| tags[key] == value }
      match ||= TAG_PATTERNS.find { |(key, pattern), _| tags[key].to_s.match?(/\A(#{pattern})\z/) }
      return match.last if match

      :tourism if tags['tourism'] || tags['historic']
    end

    def initialize(osm_poi_id, trip_id, sequence)
      @osm_poi_id = osm_poi_id
      @trip_id    = trip_id
      @sequence   = sequence
    end

    def import
      osm_poi = OsmPoi.find_by(osm_id: @osm_poi_id)
      return unless osm_poi

      trip = Trip.find(@trip_id)
      seq  = resolve_sequence(trip)

      attrs = build_attributes(osm_poi, seq)
      Waypoint.create(attrs)
    rescue ActiveRecord::RecordNotUnique
      @sequence += 1
      retry
    end

    private

    def waypoint_type_and_delay(poi_type)
      case poi_type.to_sym
      when :fuel            then [:gas_station, 900]
      when :border_crossing then [:border_crossing, 1800]
      when :toll            then [:toll_booth,          0]
      when :ferry           then [:ferry_boarding,   1800]
      when :restaurant      then [:meal,             3600]
      when :accommodation   then [:overnight,           0]
      when :tourism         then [:attraction, 1800]
      when :barrier         then [:attraction, 600]
      when :park            then [:attraction, 1800]
      when :laundry         then [:laundry, 900]
      when :place           then [:overnight,            0]
      else                       [:attraction,           0]
      end
    end

    def resolve_sequence(trip)
      taken = trip.waypoints
                  .where(sequence: @sequence..@sequence + 50)
                  .pluck(:sequence)
                  .to_set

      seq = (@sequence..@sequence + 50).find { |s| !taken.include?(s) } || @sequence + 51

      route = trip.routes
                  .joins(:waypoint_end)
                  .where('waypoints.sequence >= ?', seq)
                  .order('waypoints.sequence ASC')
                  .first

      seq -= 1 if route && seq == route.waypoint_end.sequence
      seq
    end

    def build_attributes(osm_poi, seq)
      waypoint_type, delay = waypoint_type_and_delay(osm_poi.poi_type)

      attrs = {
        trip_id: @trip_id,
        sequence: seq,
        waypoint_type: waypoint_type,
        delay: delay,
        name: osm_poi.name || osm_poi.metadata.dig('all_tags', 'note'),
        lonlat: osm_poi.lonlat,
        osm_poi_id: osm_poi.old_id
      }

      attrs[:toll] = osm_poi.toll_amount if osm_poi.toll_amount
      attrs
    end
  end
end
