# app/services/renderer/surface_styling.rb
# frozen_string_literal: true

module Renderer
  # Shared road/track surface -> display color mapping. Colors match
  # Renderer::DayTextPdfRenderer's surfaces-list palette, plus a few types
  # that only show up via route.surfaces (not the aggregated
  # significant_surfaces table): hiking legs and transit (rail/bus) legs,
  # see Routing::MergeService / Routing::GoogleMapsService.
  module SurfaceStyling
    SURFACE_COLORS = {
      water: '2266CC', asphalt: '222222', paved: '222222', concrete: '888888',
      unpaved: '8B5A2B', gravel: 'A0785A', dirt: '6B4423', ground: '6B4423',
      sand: 'D2B48C', unknown: '999999', ice: 'AACCEE', snow: 'AACCEE',
      grass: '4CAF50', cobblestone: '777777', paving_stones: '777777',
      hiking: '8B5A2B', rail: '8B0000', bus: '008080'
    }.freeze
    DEFAULT_SURFACE_COLOR = '555555'

    module_function

    def color_for(surface_type)
      SURFACE_COLORS[surface_type.to_s.downcase.to_sym] || DEFAULT_SURFACE_COLOR
    end
  end
end
