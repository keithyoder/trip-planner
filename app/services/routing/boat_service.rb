# frozen_string_literal: true

module Routing
  # Builds a boat leg. No router covers open water, so the line is drawn straight
  # from waypoint to waypoint: routing waypoints are what shape it around the
  # shore and islands.
  #
  # Returns the same LegResult as the other services, with one segment for each
  # pair of waypoints, so MergeService can combine it with driving legs.
  class BoatService
    # About 8 knots, an excursion boat. Time ashore or alongside an island is
    # the waypoint's delay, not part of the sailing.
    SPEED_KMH = 15.0

    GEO_FACTORY = RGeo::Geographic.spherical_factory(srid: 4326)

    # @param waypoints [Array<Waypoint>] the departure, then every waypoint reached by boat
    def initialize(waypoints)
      @waypoints = waypoints
    end

    # @return [LegResult]
    def fetch_leg
      LegResult.new(
        profile: 'boat',
        # Sea level.
        coordinates: @waypoints.map { |waypoint| [waypoint.lonlat.x, waypoint.lonlat.y, 0] },
        segments: @waypoints.each_cons(2).with_index.map { |(from, to), index| segment(from, to, index) },
        surfaces_values: (0...(@waypoints.size - 1)).map { |index| [index, index + 1, water] }
      )
    end

    private

    def segment(from, to, index)
      meters = distance(from, to)
      seconds = meters / (SPEED_KMH / 3.6)
      step = { instruction: "Sail to #{to.name}", distance: meters.round(1), duration: seconds.round(1),
               way_points: [index, index + 1] }

      { distance: meters.round(1), duration: seconds.round(1), steps: [step] }
    end

    def distance(from, to)
      GEO_FACTORY.point(from.lonlat.x, from.lonlat.y)
                 .distance(GEO_FACTORY.point(to.lonlat.x, to.lonlat.y))
    end

    def water = Routes::SurfaceProfile::SURFACE_TYPES[:water]
  end
end
