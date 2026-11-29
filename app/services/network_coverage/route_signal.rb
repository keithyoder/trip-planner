# frozen_string_literal: true

module NetworkCoverage
  # Splits a route's own line into consecutive stretches with and without mobile
  # signal, for the coloured route band on the printed map. Measured on the road
  # itself, so a gap is a gap however wide the carrier's coverage is beside it.
  #
  # :no_data is kept apart from :no_signal: it marks road where coverage was
  # never fetched, either because there is no source for the country or because
  # lib/tasks/coverage.rake has not been run for it. Like the route page's map,
  # this only reads what is already stored and never calls a carrier.
  #
  # == Usage
  #
  #   NetworkCoverage::RouteSignal.new(route).stretches
  #   # => [#<struct status=:signal, coordinates=[[lon, lat], ...]>, ...]
  class RouteSignal
    Stretch = Struct.new(:status, :coordinates, keyword_init: true)

    # How far apart, at most, the points tested along the road are.
    SAMPLE_METERS = 200
    # A shorter loss of signal is drawn as signal: patchy coverage would
    # otherwise turn the line into stripes too small to read on paper.
    MIN_GAP_KM = 1.0

    # @param samples [Array<Array(Float, Float, Symbol)>] lon, lat and status of
    #   each point along the road, in order. A point's status holds up to the next.
    # @return [Array<Stretch>] each ending on the point the next one starts from
    def self.stretches_from(samples)
      runs = samples.chunk_while { |a, b| a[2] == b[2] }.to_a

      stretches = runs.each_with_index.map do |run, i|
        points = run + Array(runs[i + 1]&.first(1))
        Stretch.new(status: run.first[2], coordinates: points.map { |lon, lat, _| [lon, lat] })
      end

      merge_neighbours(fill_short_gaps(stretches)).select { |stretch| stretch.coordinates.size > 1 }
    end

    # Only a gap with signal on every side of it is filled: next to road with no
    # data, calling it covered would be a guess.
    def self.fill_short_gaps(stretches)
      stretches.each_with_index.map do |stretch, i|
        neighbours = [(stretches[i - 1] if i.positive?), stretches[i + 1]].compact
        short = stretch.status == :no_signal && length_km(stretch.coordinates) < MIN_GAP_KM
        next stretch unless short && neighbours.any? && neighbours.all? { |n| n.status == :signal }

        Stretch.new(status: :signal, coordinates: stretch.coordinates)
      end
    end

    def self.merge_neighbours(stretches)
      stretches.chunk_while { |a, b| a.status == b.status }.map do |same|
        coordinates = same.first.coordinates + same.drop(1).flat_map { |stretch| stretch.coordinates.drop(1) }
        Stretch.new(status: same.first.status, coordinates: coordinates)
      end
    end

    def self.length_km(coordinates)
      coordinates.each_cons(2).sum do |(lon1, lat1), (lon2, lat2)|
        Renderer::Map::PageGeometry.haversine_km(lat1, lon1, lat2, lon2)
      end
    end

    private_class_method :fill_short_gaps, :merge_neighbours, :length_km

    def initialize(route)
      @route = route
    end

    # @return [Array<Stretch>] empty if the route has no geometry
    def stretches
      self.class.stretches_from(samples)
    end

    private

    def samples
      rows = ActiveRecord::Base.connection.select_rows(samples_sql)
      rows.map { |lon, lat, status| [lon, lat, status.to_sym] }
    end

    # @return [Hash{Integer => String}] boundary id => coverage layer, for the
    #   countries on this route whose coverage has been fetched
    def layers_with_data
      Boundary.intersecting_with_route(@route.id)
              .where(level: RouteCoverageBuilder::COUNTRY_LEVEL)
              .filter_map do |boundary|
        layer = RouteCoverageBuilder::COUNTRY_LAYERS.dig(boundary.name, :layer)
        next unless layer
        next unless Feature.exists?(trip_id: @route.trip_id, provider: RouteCoverageBuilder::PROVIDER, layer: layer)

        [boundary.id, layer]
      end.to_h
    end

    # Country and carrier polygons are huge, so both are cut into small pieces
    # near the road before each point is tested against them. An empty list of
    # countries becomes IN (NULL), which matches nothing: all :no_data.
    def samples_sql
      layers = layers_with_data

      ActiveRecord::Base.sanitize_sql_array([<<~SQL, sql_values(layers)])
        WITH line AS (
          SELECT ST_Segmentize(ST_Force2D(r.geom::geometry)::geography, :sample_meters)::geometry AS g
          FROM routes r WHERE r.id = :route_id
        ),
        countries AS MATERIALIZED (
          SELECT ST_Subdivide(ST_ClipByBox2D(b.geom::geometry, ST_Expand(line.g, 0.01)::box2d), 256) AS g
          FROM boundaries b, line
          WHERE b.id IN (:boundary_ids)
        ),
        covered AS MATERIALIZED (
          SELECT piece.g
          FROM (
            SELECT ST_Subdivide(f.geom, 256) AS g
            FROM coverage_features f, line
            WHERE f.trip_id = :trip_id AND f.provider = :provider AND f.layer IN (:layers) AND f.geom && line.g
          ) AS piece, line
          WHERE ST_Intersects(piece.g, line.g)
        ),
        points AS (
          SELECT (dump).path[1] AS position, (dump).geom AS p
          FROM (SELECT ST_DumpPoints(g) AS dump FROM line) AS dumped
        )
        SELECT ST_X(p), ST_Y(p),
               CASE
                 WHEN NOT EXISTS (SELECT 1 FROM countries c WHERE ST_Intersects(c.g, p)) THEN 'no_data'
                 WHEN EXISTS (SELECT 1 FROM covered c WHERE ST_Intersects(c.g, p)) THEN 'signal'
                 ELSE 'no_signal'
               END
        FROM points
        ORDER BY position
      SQL
    end

    def sql_values(layers)
      {
        route_id: @route.id, trip_id: @route.trip_id, provider: RouteCoverageBuilder::PROVIDER,
        boundary_ids: layers.keys, layers: layers.values, sample_meters: SAMPLE_METERS
      }
    end
  end
end
