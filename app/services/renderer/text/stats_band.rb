# app/services/renderer/text/stats_band.rb
# frozen_string_literal: true

module Renderer
  module Text
    # Compact stats band mirroring route_stats.slim's conditional logic --
    # ferry/hiking/transit columns only appear on days that actually have
    # them, matching the web view exactly.
    class StatsBand
      include Renderer::Text::DrawingPrimitives

      # Codepoints confirmed directly against icons.getbootstrap.com's own
      # per-icon Unicode listings.
      ICON_CODEPOINTS = {
        distance: "\uF832",  # bi-sign-turn-right
        driving: "\uF7E1",   # bi-car-front
        ferry: "\uF617",     # bi-water
        hiking: "\uF8FA",    # bi-person-walking
        transit: "\uF81D",   # bi-train-front
        stopped: "\uF4C2",   # bi-pause-circle
        total: "\uF41F"      # bi-hourglass-split
      }.freeze

      # Matches Bootstrap's default theme colors used by the corresponding
      # icons in route_stats.slim (text-primary/success/info/warning/danger).
      STAT_ICON_COLORS = {
        distance: '0D6EFD', driving: '198754', ferry: '0DCAF0',
        hiking: 'FFC107', transit: 'DC3545', stopped: 'FFC107', total: '0DCAF0'
      }.freeze

      def initialize(route:, locale:)
        @route = route
        @locale = locale
      end

      # @return [Float] y position the next section should start at --
      #   unchanged from `top` if there's no route_sequence to pull stats
      #   from.
      def draw(pdf, top)
        route_sequence = @route.route_sequence
        return top unless route_sequence

        ferry_dur = route_sequence.ferry_duration
        hiking_dur = route_sequence.hiking_duration
        transit_dur = route_sequence.transit_duration

        items = [
          [:distance, t_upcase('day_plan.distance'), formatted_distance_value(route_sequence.distance)],
          [:driving, t_upcase('day_plan.driving_time'), format_hours_minutes(route_sequence.driving_duration)]
        ]
        if ferry_dur&.to_i&.positive?
          items << [:ferry, t_upcase('routes.show.ferry_time'),
                    format_hours_minutes(ferry_dur)]
        end
        if hiking_dur&.to_i&.positive?
          items << [:hiking, t_upcase('routes.show.hiking_time'),
                    format_hours_minutes(hiking_dur)]
        end
        if transit_dur&.to_i&.positive?
          items << [:transit, t_upcase('routes.show.transit_time'),
                    format_hours_minutes(transit_dur)]
        end
        items << [:stopped, t_upcase('routes.show.stopped_time'), format_hours_minutes(route_sequence.stopped_time)]
        items << [:total, t_upcase('routes.show.total_time'), format_hours_minutes(route_sequence.total_duration)]

        area = pdf.bounds
        band_height = 32
        col_width = area.width / items.size

        pdf.stroke_color('DDDDDD')
        pdf.line_width(0.5)
        pdf.stroke_line([area.left, top], [area.right, top])
        pdf.stroke_line([area.left, top - band_height], [area.right, top - band_height])
        pdf.stroke_color('000000')
        pdf.line_width(1)

        items.each_with_index do |(kind, label, value), i|
          col_x = area.left + (i * col_width)
          icon_x = col_x + (col_width * 0.10)
          text_x = col_x + (col_width * 0.28)

          draw_icon(pdf, kind, at: [icon_x, top - (band_height * 0.60)],
                               size: 14, color: STAT_ICON_COLORS[kind])

          pdf.fill_color('888888')
          pdf.font_size(6) do
            pdf.text_box(label, at: [text_x, top - 8], width: col_width * 0.65, height: 8)
          end
          pdf.fill_color('000000')
          pdf.font_size(10) do
            pdf.text_box(value || '\u2014', at: [text_x, top - 16], width: col_width * 0.65, height: 11,
                                            style: :bold)
          end
        end

        top - band_height - 12
      end
    end
  end
end
