# app/services/renderer/text/solar_band.rb
# frozen_string_literal: true

module Renderer
  module Text
    # Dark band mirroring the web app's solar-information banner: dawn,
    # sunrise, sunset, dusk, day length -- each with its matching icon.
    class SolarBand
      include Renderer::Text::DrawingPrimitives

      # Codepoints confirmed directly against icons.getbootstrap.com's own
      # per-icon Unicode listings.
      ICON_CODEPOINTS = {
        dawn: "\uF496",       # bi-moon-stars
        sunrise: "\uF5A5",    # bi-sunrise
        sunset: "\uF5A7",     # bi-sunset
        dusk: "\uF497",       # bi-moon
        day_length: "\uF5A2"  # bi-sun
      }.freeze

      SOLAR_ICON_COLORS = {
        dawn: '0DCAF0', sunrise: 'FFC107', sunset: 'FD7E14', dusk: '0D6EFD', day_length: 'FFC107'
      }.freeze
      SOLAR_BAND_BG = '2B2F33'

      def initialize(route:, locale:)
        @route = route
        @locale = locale
      end

      # @return [Float] y position the next section should start at --
      #   unchanged from `top` if there's no date to compute solar
      #   position from.
      def draw(pdf, top)
        date = @route.route_sequence&.date
        return top unless date

        start_solar = @route.waypoint_start.solar_position(date)
        end_solar = @route.waypoint_end.solar_position(date)

        items = [
          [:dawn, t_upcase('routes.show.dawn'), localized_time(start_solar&.dawn)],
          [:sunrise, t_upcase('routes.show.sunrise'), localized_time(start_solar&.sunrise)],
          [:sunset, t_upcase('routes.show.sunset'), localized_time(end_solar&.sunset)],
          [:dusk, t_upcase('routes.show.dusk'), localized_time(end_solar&.dusk)],
          [:day_length, t_upcase('routes.show.day_length'), format_hours_minutes(start_solar&.day_length)]
        ]

        area = pdf.bounds
        band_height = 34
        col_width = area.width / items.size

        pdf.fill_color(SOLAR_BAND_BG)
        pdf.fill_rectangle([area.left, top], area.width, band_height)
        pdf.fill_color('000000')

        items.each_with_index do |(kind, label, value), i|
          col_x = area.left + (i * col_width)
          icon_x = col_x + (col_width * 0.14)
          text_x = col_x + (col_width * 0.32)

          draw_icon(pdf, kind, at: [icon_x, top - (band_height * 0.62)],
                               size: 16, color: SOLAR_ICON_COLORS[kind])

          pdf.fill_color('FFFFFF')
          pdf.font_size(6) do
            pdf.text_box(label, at: [text_x, top - 9], width: col_width * 0.6, height: 8)
          end
          pdf.font_size(9) do
            pdf.text_box(value || '\u2014', at: [text_x, top - 17], width: col_width * 0.6,
                                            height: 11, style: :bold)
          end
        end

        pdf.fill_color('000000')
        top - band_height - 10
      end
    end
  end
end
