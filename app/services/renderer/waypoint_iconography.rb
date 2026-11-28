# app/services/renderer/waypoint_iconography.rb
# frozen_string_literal: true

module Renderer
  # Shared Bootstrap Icons mapping for waypoint markers -- used by
  # Renderer::DayTextPdfRenderer's stops list and by
  # Renderer::MapDrawingPrimitives (map pins), so a new waypoint_type only
  # needs to be taught an icon/color once.
  #
  # Codepoints confirmed directly against icons.getbootstrap.com's own
  # per-icon Unicode listings.
  module WaypointIconography
    ICON_FONT = 'BootstrapIcons'

    ICON_CODEPOINTS = {
      stop: "\uF3E7",            # bi-geo-alt-fill (fallback for unmapped types)
      overnight: "\uF495",       # bi-moon-stars-fill
      meal: "\uF7EA",            # bi-cup-hot-fill
      ferry: "\uF617",           # bi-water
      toll_booth: "\uF632",      # bi-cash-coin
      border_crossing: "\uF52F", # bi-shield-check
      gas_station: "\uF83D",     # bi-fuel-pump-fill
      attraction: "\uF219",      # bi-camera-fill
      routing: "\uF545",         # bi-signpost-2-fill
      parking: "\uF7E0",         # bi-car-front-fill
      bank: "\uF638",            # bi-currency-exchange
      laundry: "\uF8EF"          # bi-luggage-fill
    }.freeze

    WAYPOINT_TYPE_ICONS = {
      'overnight' => :overnight,
      'meal' => :meal,
      'ferry_boarding' => :ferry,
      'ferry_disembarkment' => :ferry,
      'toll_booth' => :toll_booth,
      'border_crossing' => :border_crossing,
      'gas_station' => :gas_station,
      'attraction' => :attraction,
      'routing' => :routing,
      'parking' => :parking,
      'bank' => :bank,
      'laundry' => :laundry
    }.freeze

    STOP_ICON_COLOR = 'A02020'

    WAYPOINT_TYPE_COLORS = {
      'overnight' => '6F42C1',
      'meal' => 'FD7E14',
      'ferry_boarding' => '0DCAF0',
      'ferry_disembarkment' => '0D6EFD',
      'toll_booth' => '198754',
      'border_crossing' => 'DC3545',
      'gas_station' => 'FFC107',
      'attraction' => 'D63384',
      'routing' => '6C757D',
      'parking' => '6C757D',
      'bank' => '2CA02C',
      'laundry' => '17A2B8'
    }.freeze

    def icon_for(waypoint_type)
      WAYPOINT_TYPE_ICONS[waypoint_type.to_s] || :stop
    end

    def color_for(waypoint_type)
      WAYPOINT_TYPE_COLORS[waypoint_type.to_s] || STOP_ICON_COLOR
    end
  end
end
