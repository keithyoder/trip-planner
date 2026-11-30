# frozen_string_literal: true

module Routes
  module SurfaceProfile
    extend ActiveSupport::Concern

    SURFACE_TYPES = {
      unknown: 0,
      paved: 1,
      unpaved: 2,
      asphalt: 3,
      concrete: 4,
      cobblestone: 5,
      metal: 6,
      wood: 7,
      compacted_gravel: 8,
      fine_gravel: 9,
      gravel: 10,
      dirt: 11,
      ground: 12,
      ice: 13,
      paving_stones: 14,
      sand: 15,
      woodchips: 16,
      grass: 17,
      grass_paver: 18,
      sett: 19,
      # Synthetic types — not from ORS, assigned during multi-leg merge
      water: 100, # ferry crossings
      hiking: 101, # foot-hiking profile legs
      rail: 102, # transit rail (train, metro, tram)
      bus: 103 # transit bus
    }.freeze

    # Surfaces that are the same road for our purposes are shown as one, under
    # the key on the right. Routes keep ORS's own codes, so this only changes
    # what is displayed. A type not listed here is shown as itself.
    SURFACE_GROUPS = {
      asphalt: :paved,
      concrete: :paved,
      unpaved: :dirt,
      ground: :dirt,
      gravel: :dirt,
      compacted_gravel: :dirt,
      fine_gravel: :dirt,
      paving_stones: :cobblestone,
      sett: :cobblestone
    }.freeze

    # @param code [Integer] a surface code as stored on a route
    # @return [Symbol] the surface it is shown as, :unknown for a code we lack
    def self.surface_group(code)
      type = SURFACE_TYPES.key(code) || :unknown
      SURFACE_GROUPS.fetch(type, type)
    end

    # @param surface_type [Symbol, String] as returned by .surface_group
    # @return [String] its name, readable even before anyone has translated it
    def self.surface_name(surface_type, locale: I18n.locale)
      key = surface_type.to_s
      I18n.t("surface_types.#{key}", locale: locale, default: key.tr('_', ' ').capitalize)
    end

    # Groups surfaces into broader categories for simplified display.
    # Useful for colour-coding the map without needing 19 different colours.
    #
    # :cobblestone groups cobblestone, paving_stones, and sett — all hard-set
    # stone surfaces that share similar driving characteristics and warrant their
    # own colour distinct from smooth tarmac (:paved).
    SURFACE_CATEGORIES = {
      unknown: :unknown,
      paved: :paved,
      unpaved: :unpaved,
      asphalt: :paved,
      concrete: :paved,
      cobblestone: :cobblestone,
      metal: :paved,
      wood: :unpaved,
      compacted_gravel: :unpaved,
      fine_gravel: :unpaved,
      gravel: :unpaved,
      dirt: :unpaved,
      ground: :unpaved,
      ice: :unpaved,
      paving_stones: :cobblestone,
      sand: :unpaved,
      woodchips: :unpaved,
      grass: :unpaved,
      grass_paver: :unpaved,
      sett: :cobblestone,
      water: :water,
      hiking: :hiking,
      rail: :rail,
      bus: :bus
    }.freeze

    # Value object for a single surface segment with its geometry.
    # points is an array of [lat, lon] pairs following the road.
    SurfaceSegment = Data.define(
      :surface_type,    # Symbol  — e.g. :paved, :dirt (see SURFACE_GROUPS)
      :category,        # Symbol  — :paved | :cobblestone | :unpaved | :water | :hiking | :unknown
      :start_index,     # Integer — index into route geometry
      :end_index,       # Integer — index into route geometry
      :points           # Array<Array<Float>> — [[lat, lon], ...] for map rendering
    )

    # Value object for the overall surface summary.
    SurfaceSummary = Data.define(
      :surface_type,    # Symbol
      :category,        # Symbol  — :paved | :cobblestone | :unpaved | :water | :hiking | :unknown
      :distance,        # Units::Distance
      :percent          # Float
    )

    included do
      # Returns each contiguous surface segment with its geometry points.
      # Useful for rendering surface-coded polylines on a map.
      #
      # Adjacent segments share a junction point in the geometry (the end of
      # one segment is the same coordinate as the start of the next). To avoid
      # the previous segment's colour appearing to bleed into the next, the
      # junction point is skipped on all segments after the first — i.e. each
      # segment's draw range starts one point past its start_index. Segments
      # that would have fewer than 2 drawable points after skipping are dropped.
      #
      # @return [Array<SurfaceSegment>]
      def surface_segments
        return [] unless surfaces && geom
        return [] unless surfaces['values']

        geometry_points = geom.points
        max_idx = geometry_points.size - 1

        surfaces['values'].each_with_index.filter_map do |(start_idx, end_idx, surface_code), i|
          type     = Routes::SurfaceProfile.surface_group(surface_code)
          category = SURFACE_CATEGORIES.fetch(type, :unknown)

          clamped_start = start_idx.clamp(0, max_idx)
          clamped_end   = end_idx.clamp(0, max_idx)

          # Skip the shared junction point on all segments after the first.
          # The junction belongs to the tail of the preceding segment.
          draw_start = i.zero? ? clamped_start : (clamped_start + 1).clamp(0, max_idx)

          points = geometry_points[draw_start..clamped_end].map { |p| [p.y, p.x] }

          # Need at least 2 points to draw a visible polyline
          next if points.size < 2

          SurfaceSegment.new(
            surface_type: type,
            category: category,
            start_index: clamped_start,
            end_index: clamped_end,
            points: points
          )
        end
      end

      # Returns the overall surface breakdown from the ORS summary, one entry per
      # group of surfaces, longest first.
      # Useful for displaying a legend or surface breakdown chart.
      #
      # @return [Array<SurfaceSummary>]
      def surface_summary
        return [] unless surfaces
        return [] unless surfaces['summary']

        distance_unit = I18n.t('units.distance').to_sym

        surfaces['summary']
          .group_by { |s| Routes::SurfaceProfile.surface_group(s['value'].to_i) }
          .map do |type, entries|
            SurfaceSummary.new(
              surface_type: type,
              category: SURFACE_CATEGORIES.fetch(type, :unknown),
              distance: Units::Distance.new(entries.sum { |s| s['distance'].to_f }).to_units(distance_unit),
              percent: entries.sum { |s| s['amount'].to_f }
            )
          end
          .sort_by { |s| -s.percent }
      end

      # Convenience grouping of segments by category for map rendering.
      # Returns a hash of :paved, :cobblestone, :unpaved, :water, :hiking, :unknown
      # each mapped to their segments.
      #
      # @return [Hash<Symbol, Array<SurfaceSegment>>]
      def surface_segments_by_category
        surface_segments.group_by(&:category)
      end
    end
  end
end
