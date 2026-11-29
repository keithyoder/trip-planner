# app/services/renderer/map/decorations.rb
# frozen_string_literal: true

module Renderer
  module Map
    # Title box, scale bar, north arrow and map credit -- the small chrome
    # drawn once per full map page. Mixed into Renderer::Map::Pdf only (an
    # inset never gets its own title/scale/compass). Includers must define
    # @route and @locale (used by plan_title_box).
    module Decorations
      TitleBox = Struct.new(:title, :date, :rect, keyword_init: true)

      TITLE_SIZE = 15
      DATE_SIZE = 10
      TITLE_PADDING = 10

      # Sizes the title box to its text and picks where it goes, before anything
      # is drawn, so that the close-up boxes can stay clear of it.
      def plan_title_box(pdf, area, avoid_points, part_number = 1, total_parts = 1)
        title = "#{@route.waypoint_start.name} \u2192 #{@route.waypoint_end.name}"
        title += " (Part #{part_number} of #{total_parts})" if total_parts > 1
        day = @route.route_sequence&.date
        date = day && I18n.l(day, format: :day_plan, locale: @locale)

        text_width = [pdf.width_of(title, size: TITLE_SIZE, style: :bold),
                      date ? pdf.width_of(date, size: DATE_SIZE) : 0].max
        width = [text_width + (2 * TITLE_PADDING), area.width * 0.6].min
        rect = Renderer::Map::TitlePlacement.choose(area, width, date ? 40 : 28, avoid_points)

        TitleBox.new(title: title, date: date, rect: rect)
      end

      def draw_title_box(pdf, box)
        left, right, bottom, top = box.rect.values_at(:left, :right, :bottom, :top)
        width = right - left

        pdf.fill_color('FFFFFF')
        pdf.transparent(0.9) { pdf.fill_rectangle([left, top], width, top - bottom) }
        pdf.line_width(0.75)
        pdf.stroke_color('333333')
        pdf.stroke_rectangle([left, top], width, top - bottom)
        pdf.stroke_color('000000')
        pdf.line_width(1)
        pdf.fill_color('000000')

        # A long pair of names shrinks to fit rather than being cut off.
        pdf.text_box(box.title, at: [left + 4, top - 6], width: width - 8, height: 20, size: TITLE_SIZE,
                                style: :bold, align: :center, overflow: :shrink_to_fit)

        return unless box.date

        pdf.fill_color('555555')
        pdf.text_box(box.date, at: [left + 4, top - 25], width: width - 8, height: 13, size: DATE_SIZE,
                               align: :center, overflow: :shrink_to_fit)
        pdf.fill_color('000000')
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

      # Bottom right, low enough to stay under an inset placed in that corner.
      def draw_attribution(pdf, area, text)
        pdf.font_size(5) do
          width = pdf.width_of(text) + 4
          pdf.fill_color('FFFFFF')
          pdf.transparent(0.8) { pdf.fill_rectangle([area.right - width, area.bottom + 8], width, 8) }
          pdf.fill_color('000000')
          pdf.draw_text(text, at: [area.right - width + 2, area.bottom + 2])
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
