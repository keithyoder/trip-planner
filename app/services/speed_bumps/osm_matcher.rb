module SpeedBumps
  class OsmMatcher
    MATCH_RADIUS_METERS = 30
    READ_TIMEOUT = 60

    def initialize(match_radius_meters: MATCH_RADIUS_METERS)
      @match_radius_meters = match_radius_meters
    end

    # @param events [Array<Hash>] output of SpeedBumps::Detector#detect
    # @return [Array<Hash>] the subset with no matching OSM node nearby
    def unmatched(events)
      return [] if events.empty?

      existing_nodes = fetch_existing_nodes(events)
      events.reject { |event| existing_node_nearby?(event, existing_nodes) }
    end

    private

    attr_reader :match_radius_meters

    # One request covering every event's location, instead of one request
    # per event -- both far faster and more polite to Overpass's public
    # instance, which explicitly discourages rapid small queries.
    def fetch_existing_nodes(events)
      unions = events.map { |e| "node(around:#{match_radius_meters},#{e[:lat]},#{e[:lon]})[traffic_calming];" }.join
      query = "[out:json][timeout:60];(#{unions});out body;"

      response = Overpass::Client.new(read_timeout: READ_TIMEOUT).query(query)
      (response['elements'] || []).map { |el| [el['lat'], el['lon']] }
    rescue Overpass::Client::Error => e
      Rails.logger.warn("[SpeedBumps::OsmMatcher] Overpass query failed: #{e.message}")
      [] # fail open -- better to export a possible duplicate than silently drop a real find
    end

    def existing_node_nearby?(event, existing_nodes)
      existing_nodes.any? do |lat, lon|
        distance_meters(event[:lat], event[:lon], lat, lon) <= match_radius_meters
      end
    end

    def distance_meters(lat1, lon1, lat2, lon2)
      Geocoder::Calculations.distance_between([lat1, lon1], [lat2, lon2], units: :km) * 1000
    end
  end
end
