# frozen_string_literal: true

module Routing
  # Handles OpenRouteService API interactions for driving and walking legs.
  #
  # Responsibilities:
  # - Splitting waypoints into contiguous non-transit legs by profile
  # - Fetching geometry (with elevation), segments, and surface data from ORS for each leg
  #
  # Merge and persist is handled by Routing::MergeService, which combines
  # LegResult objects from multiple routing backends (ORS, GoogleMapsService).
  #
  # @example
  #   legs = Routing::OrsService.new(route).fetch_legs
  #   Routing::MergeService.new(route, legs).call
  #
  class OrsService
    def initialize(route)
      @route = route
    end

    # Fetches all non-transit legs from ORS.
    #
    # @return [Array<LegResult>]
    def fetch_legs
      waypoint_legs.map { |leg| fetch_single_leg(leg[:profile], leg[:coordinates]) }
    end

    # Fetches a single ORS leg for the given profile and coordinates.
    # Called directly by CalculateRouteJob when orchestrating mixed-profile routes.
    #
    # If ORS reports an unroutable coordinate, that coordinate is removed and
    # the request is retried automatically. Recurses until the request succeeds
    # or fewer than 2 coordinates remain (in which case an empty LegResult is
    # returned). Handles sequences of consecutive unroutable waypoints.
    #
    # @param profile     [String]  ORS profile e.g. 'driving-car', 'foot-hiking'
    # @param coordinates [Array]   [[lon, lat], ...]
    # @return [LegResult]
    def fetch_single_leg(profile, coordinates)
      Rails.logger.debug "[OrsService] Fetching #{profile} leg with #{coordinates.size} waypoints"

      response = client.post(
        "/openrouteservice/v2/directions/#{profile}/geojson",
        request_body(profile, coordinates)
      )

      feature = response[:features].first
      extras  = feature[:properties][:extras] || {}
      surface = extras[:surface] || {}

      LegResult.new(
        profile: profile,
        coordinates: feature[:geometry][:coordinates],
        segments: feature[:properties][:segments],
        surfaces_values: surface[:values] || []
      )
    rescue StandardError => e
      bad_index = unroutable_coordinate_index(e.message)

      raise unless bad_index && bad_index < coordinates.size

      bad_coord = coordinates[bad_index]
      Rails.logger.warn "[OrsService] Skipping unroutable coordinate #{bad_index} " \
                        "(#{bad_coord.join(', ')}) and retrying: #{e.message}"
      pruned = coordinates.dup.tap { |c| c.delete_at(bad_index) }

      if pruned.size < 2
        Rails.logger.warn '[OrsService] Too few coordinates remain after skipping unroutable points; returning empty leg'
        return LegResult.new(profile: profile, coordinates: [], segments: [], surfaces_values: [])
      end

      fetch_single_leg(profile, pruned)
    end

    private

    def request_body(profile, coordinates)
      body = {
        elevation: true,
        extra_info: %w[tollways surface waycategory waytype],
        coordinates: coordinates
      }
      # Without this, ORS can answer a driving request with a turn that OSM
      # restrictions forbid: at the BR-158 / GO-221 interchange by Caiapônia it
      # turned left across the median instead of taking the ramps. It also asks
      # ORS not to double back at intermediate waypoints. Walking needs neither.
      body[:continue_straight] = true if profile.start_with?('driving-')
      body
    end

    # Groups consecutive non-transit waypoint pairs into legs by profile.
    #
    # Transit waypoints are skipped entirely and act as chunk boundaries —
    # pairs on either side of a transit gap are not merged even if they share
    # the same profile.
    #
    # @return [Array<Hash>] each with :profile and :coordinates
    def waypoint_legs
      waypoints
        .each_cons(2)
        .chunk_while { |(_a1, b1), (_a2, b2)| !b1.transit? && !b2.transit? && b1.profile == b2.profile }
        .reject { |pairs| pairs.first[1].transit? }
        .map do |pairs|
          profile       = pairs.first[1].profile
          leg_waypoints = [pairs.first.first, *pairs.map(&:last)]
          {
            profile: profile,
            coordinates: leg_waypoints.map { |wp| [wp.lonlat.x, wp.lonlat.y] }
          }
        end
    end

    # -- Helpers -----------------------------------------------------------

    # Parses the ORS error message to extract the 0-based coordinate index of
    # an unroutable point.
    #
    # Expected format: "Could not find routable point within a radius of X
    #                   meters of specified coordinate N: lon lat."
    #
    # @param message [String]
    # @return [Integer, nil]
    def unroutable_coordinate_index(message)
      match = message.match(/coordinate\s+(\d+):/i)
      match&.[](1)&.to_i
    end

    def waypoints
      @waypoints ||= @route.waypoints.to_a
    end

    def client
      @client ||= OpenRouteService.new
    end
  end
end
