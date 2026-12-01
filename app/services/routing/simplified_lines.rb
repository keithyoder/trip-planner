# frozen_string_literal: true

module Routing
  # Route lines thinned for drawing on a Leaflet map. A full line is far more
  # detail than a screen shows: a whole trip at full detail adds megabytes to
  # the page. ST_Simplify thins by shape rather than by count, so bends keep
  # their points, straights lose them, and both ends of each line survive.
  class SimplifiedLines
    # Tolerances in degrees: how far the drawn line may stray from the real one.
    DAY_TOLERANCE = 0.00005 # about 5 m, one route on its own
    TRIP_TOLERANCE = 0.0002 # about 22 m, every route of a trip at once

    # @param routes [ActiveRecord::Relation<Route>]
    # @param tolerance [Float] degrees
    # @return [Array<Array<Array(Float, Float)>>] one [[lat, lon], ...] per route
    #   that has a geometry, which is the shape L.polyline takes
    def self.call(routes, tolerance:)
      simplified = Arel.sql(
        Route.sanitize_sql_array(['ST_AsGeoJSON(ST_Simplify(routes.geom::geometry, ?), 5)', tolerance])
      )
      routes.where.not(geom: nil).pluck(simplified).map do |json|
        JSON.parse(json)['coordinates'].map { |lon, lat| [lat, lon] }
      end
    end
  end
end
