# app/services/renderer/text/pdf.rb
# frozen_string_literal: true

module Renderer
  module Text
    # Renders a single day's companion TEXT page -- meant to face the map
    # page from Renderer::Map::Pdf in a printed book. Layout, top to
    # bottom:
    #
    #   - Title (waypoint_start -> waypoint_end) + date
    #   - A row of quick stats: sunrise, sunset, distance, driving time
    #   - Road surface percentages
    #   - A table of stops: name, arrival time, weather
    #   - The day's narrative notes, flowed across columns
    #
    # This class itself is just the page lifecycle -- title, page
    # creation, and sequencing the draw. The actual content is split
    # across:
    #
    #   - Renderer::Text::DrawingPrimitives -- shared icon/text-formatting
    #                                            helpers
    #   - Renderer::Text::WaypointTimes     -- arrival/departure time
    #                                            computation
    #   - Renderer::Text::SolarBand         -- dawn/sunrise/sunset/dusk
    #   - Renderer::Text::StatsBand         -- distance/driving/ferry/etc
    #   - Renderer::Text::SurfacesList      -- road surface percentages
    #   - Renderer::Text::BudgetList        -- this day's budget slice
    #   - Renderer::Text::StopsList         -- per-stop arrival/weather
    #   - Renderer::Text::Narrative         -- the day's written notes
    #
    # Reuses existing app logic rather than re-deriving it: sunrise/sunset
    # via Waypoint#solar_position, surfaces via Route#significant_surfaces,
    # totals via RouteSequence#driving_duration and #distance.
    #
    # KNOWN GAPS:
    #   - Narrative's column_box will add a new page if a day's text
    #     overflows the remaining space -- not prevented here.
    #
    # == Usage
    #
    #   Renderer::Text::Pdf.new(route, locale: 'en').render_to_pdf.render_file('/tmp/day_text.pdf')
    #
    #   # composing into a larger book -- like Renderer::Map::Pdf, #draw
    #   # owns its own page creation, so no preceding pdf.start_new_page
    #   # needed:
    #   Renderer::Text::Pdf.new(route, locale: 'en').draw(pdf)
    #
    class Pdf
      FONT_DIR = Rails.root.join('app', 'assets', 'fonts')
      LEFT_BOX_PADDING = 8
      LEFT_BOX_MARGIN = 10
      LEFT_BOX_BORDER_COLOR = 'DDDDDD'

      # @param budget [Budget, nil] Pass a pre-built Budget to share across
      #   multiple days' renderers -- Budget.new(trip) recomputes costs for
      #   the ENTIRE trip, so building one per day when generating a full
      #   multi-day book means redundant whole-trip computation each time.
      #   If omitted, this renderer builds its own (fine for one-off use).
      def initialize(route, locale: 'en', budget: nil, budget_currency: :brl)
        @route = route
        @locale = locale
        @budget = budget || Budget.new(route.trip, currency: budget_currency)

        waypoint_times = Renderer::Text::WaypointTimes.new(route).call

        @solar_band = Renderer::Text::SolarBand.new(route: route, locale: locale)
        @stats_band = Renderer::Text::StatsBand.new(route: route, locale: locale)
        @surfaces_list = Renderer::Text::SurfacesList.new(route: route, locale: locale)
        @budget_list = Renderer::Text::BudgetList.new(route: route, locale: locale, budget: @budget,
                                                      budget_currency: budget_currency)
        @stops_list = Renderer::Text::StopsList.new(route: route, locale: locale, waypoint_times: waypoint_times)
        @narrative = Renderer::Text::Narrative.new(route: route, locale: locale)
      end

      def render_to_pdf(page_size: 'LETTER', margin: 36)
        pdf = Prawn::Document.new(page_size: page_size, margin: margin, skip_page_creation: true)
        draw(pdf, page_size: page_size)
        pdf
      end

      def draw(pdf, page_size: 'LETTER')
        pdf.start_new_page(layout: :portrait, size: page_size)
        setup_fonts(pdf)

        y = draw_title(pdf)
        y = @solar_band.draw(pdf, y)
        y = @stats_band.draw(pdf, y)
        draw_left_column_and_narrative(pdf, y)
      end

      private

      # NOTE: bootstrap-icons.ttf is not bundled with this file -- download
      # it from the official release and place it at
      # app/assets/fonts/bootstrap-icons.ttf.
      def setup_fonts(pdf)
        pdf.font_families.update(
          'DejaVuSans' => {
            normal: FONT_DIR.join('DejaVuSans.ttf').to_s,
            bold: FONT_DIR.join('DejaVuSans-Bold.ttf').to_s,
            italic: FONT_DIR.join('DejaVuSans-Oblique.ttf').to_s,
            bold_italic: FONT_DIR.join('DejaVuSans-BoldOblique.ttf').to_s
          },
          Renderer::WaypointIconography::ICON_FONT => {
            normal: FONT_DIR.join('bootstrap-icons.ttf').to_s
          }
        )
        pdf.font('DejaVuSans')
      end

      # @return [Float] y position the next section should start at
      def draw_title(pdf)
        area = pdf.bounds
        title = "#{@route.waypoint_start.name} \u2192 #{@route.waypoint_end.name}"
        date = @route.route_sequence&.date

        pdf.font_size(20) do
          pdf.text_box(title, at: [area.left, area.top], width: area.width, height: 26,
                              align: :center, style: :bold)
        end

        y = area.top - 30

        if date
          pdf.font_size(12) do
            pdf.text_box(I18n.l(date, format: :day_plan, locale: @locale), at: [area.left, y],
                                                                           width: area.width, height: 16, align: :center, color: '555555')
          end
          y -= 20
        end

        pdf.stroke_color('CCCCCC')
        pdf.line_width(0.5)
        pdf.stroke_line([area.left, y], [area.right, y])
        pdf.stroke_color('000000')
        pdf.line_width(1)

        y - 16
      end

      # Left third: surfaces, budget, and stops stacked vertically, each in
      # its own bordered box with margin between them. Right two-thirds:
      # the day's narrative, flowing across that combined width -- sharing
      # this same page/row rather than starting on a page of its own.
      def draw_left_column_and_narrative(pdf, top)
        area = pdf.bounds
        gutter = area.width * 0.03
        col_width = (area.width - (gutter * 2)) / 3.0

        left_x = area.left
        narrative_x = left_x + col_width + gutter
        narrative_width = (col_width * 2) + gutter

        y = draw_boxed_section(pdf, top, x: left_x, width: col_width) do |bt, bx, bw|
          @surfaces_list.draw(pdf, bt, x: bx, width: bw)
        end
        y = draw_boxed_section(pdf, y, x: left_x, width: col_width) do |bt, bx, bw|
          @budget_list.draw(pdf, bt, x: bx, width: bw)
        end
        draw_boxed_section(pdf, y, x: left_x, width: col_width) do |bt, bx, bw|
          @stops_list.draw(pdf, bt, x: bx, width: bw)
        end

        @narrative.draw(pdf, top, x: narrative_x, width: narrative_width)
      end

      # Draws a bordered, padded box around whatever the block draws
      # inside it. If the block draws nothing -- a day with no significant
      # surface variety, say -- it returns its `top` argument completely
      # unchanged, which this detects and skips drawing an empty box for
      # entirely.
      def draw_boxed_section(pdf, top, x:, width:)
        inner_x = x + LEFT_BOX_PADDING
        inner_width = width - (LEFT_BOX_PADDING * 2)
        inner_top = top - LEFT_BOX_PADDING

        content_bottom = yield(inner_top, inner_x, inner_width)
        return top if content_bottom == inner_top

        box_bottom = content_bottom - LEFT_BOX_PADDING
        pdf.stroke_color(LEFT_BOX_BORDER_COLOR)
        pdf.line_width(0.75)
        pdf.stroke_rounded_rectangle([x, top], width, top - box_bottom, 4)
        pdf.stroke_color('000000')
        pdf.line_width(1)

        box_bottom - LEFT_BOX_MARGIN
      end
    end
  end
end
