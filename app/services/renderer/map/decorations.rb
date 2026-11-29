# app/services/renderer/map/decorations.rb
# frozen_string_literal: true

module Renderer
  module Map
    # Title band, scale bar, and north arrow -- the small cosmetic chrome
    # drawn once per full map page. Mixed into Renderer::Map::Pdf only (an
    # inset never gets its own title/scale/compass). Includers must define
    # @route and @locale (used by draw_title_band).
    module Decorations
      def draw_title_band(pdf, area, part_number = 1, total_parts = 1)
        title = "#{@route.waypoint_start.name} \u2192 #{@route.waypoint_end.name}"
        title += " (Part #{part_number} of #{total_parts})" if total_parts > 1
        day = @route.route_sequence&.date
        date = day && I18n.l(day, format: :day_plan, locale: @locale)
        band_height = date ? 46 : 30

        pdf.fill_color('FFFFFF')
        pdf.transparent(0.85) { pdf.fill_rectangle([area.left, area.top], area.width, band_height) }
        pdf.fill_color('000000')

        pdf.font_size(16) do
          pdf.text_box(title, at: [area.left, area.top - 8], width: area.width, height: 22,
                              align: :center, style: :bold)
        end

        return unless date

        pdf.font_size(10) do
          pdf.text_box(date, at: [area.left, area.top - 30], width: area.width, height: 16,
                             align: :center, color: '555555')
        end
      end

      def draw_scale_bar(pdf, bbox, area)
        mid_lat = (bbox[:lat_min] + bbox[:lat_max]) / 2.0
        width_km = Renderer::Map::PageGeometry.haversine_km(mid_lat, bbox[:lon_min], mid_lat, bbox[:lon_max])
        bar_km = nice_scale_length(width_km)
        bar_points = (bar_km / width_km) * area.width

        x0 = area.left + 4
        y0 = area.bottom + 4
        x1 = x0 + bar_points

        pdf.line_width(1.5)
        pdf.stroke_color('000000')
        pdf.stroke_line([x0, y0], [x1, y0])
        pdf.stroke_line([x0, y0], [x0, y0 + 4])
        pdf.stroke_line([x1, y0], [x1, y0 + 4])

        pdf.font_size(7) do
          pdf.fill_color('FFFFFF')
          pdf.draw_text("#{bar_km} km", at: [x0 - 0.5, y0 + 5.5])
          pdf.fill_color('000000')
          pdf.draw_text("#{bar_km} km", at: [x0, y0 + 6])
        end
      end

      def nice_scale_length(visible_width_km)
        candidates = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000]
        target = visible_width_km * 0.25
        candidates.min_by { |c| (c - target).abs }
      end

      def draw_north_arrow(pdf, area)
        x = area.right - 20
        y_base = area.top - 24
        y_tip = area.top - 8

        pdf.fill_color('FFFFFF')
        pdf.fill_polygon([x + 0.6, y_tip + 0.6], [x - 4.4, y_base + 0.6], [x + 5.6, y_base + 0.6])
        pdf.fill_color('000000')
        pdf.fill_polygon([x, y_tip], [x - 5, y_base], [x + 5, y_base])

        pdf.font_size(8) do
          pdf.fill_color('FFFFFF')
          pdf.draw_text('N', at: [x - 2.4, y_base - 9.4])
          pdf.fill_color('000000')
          pdf.draw_text('N', at: [x - 3, y_base - 10])
        end
      end
    end
  end
end
