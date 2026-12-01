# frozen_string_literal: true

module Routing
  # Adds elevation to a leg that arrived without any. OpenRouteService directions
  # include it, so this is only for transit legs from Google.
  #
  # The values are written onto the points we already have, never swapped for the
  # line the elevation service returns: it drops points anywhere along a line
  # (over water, for one), and every step and surface refers to a point by its
  # position.
  class Elevation
    PATH = '/openelevationservice/v0/line'
    # The most points the service takes in one request.
    POINT_LIMIT = 1999

    def initialize(client: OpenRouteService.new)
      @client = client
    end

    # @param coordinates [Array<Array<Numeric>>] [lon, lat, elevation, ...]
    # @return [Array<Array<Numeric>>] the same points in the same order, with the
    #   elevation filled in; a point the service left out repeats the last known one
    def fill(coordinates)
      return coordinates if coordinates.empty?

      found = elevations(coordinates)
      raise "no elevation returned for any of #{coordinates.size} points" if found.empty?

      # Points before the first answer take that first one.
      last = coordinates.lazy.filter_map { |point| found[key(point)] }.first
      coordinates.map do |point|
        last = found.fetch(key(point), last)
        [point[0], point[1], last, *point.drop(3)]
      end
    end

    private

    # { [lon, lat] => elevation } for every point the service answered.
    def elevations(coordinates)
      chunks(coordinates).flat_map { |chunk| request(chunk) }
                         .to_h { |point| [key(point), point[2]] }
    end

    # Neighbouring chunks share a point, so none is left with the single point a
    # line cannot be made of.
    def chunks(coordinates)
      starts = 0.step([coordinates.size - 2, 0].max, POINT_LIMIT - 1)
      starts.map { |start| coordinates[start, POINT_LIMIT] }
    end

    def request(chunk)
      line = { 'type' => 'LineString', 'coordinates' => chunk.map { |point| point.first(2) } }
      @client.post(PATH, { format_in: 'geojson', geometry: line }).fetch(:geometry).fetch(:coordinates)
    end

    # About a metre: enough to match a point whose decimals the service rewrote.
    def key(point) = [point[0].round(5), point[1].round(5)]
  end
end
