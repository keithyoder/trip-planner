# app/services/renderer/text/stops_list.rb
# frozen_string_literal: true

module Renderer
  module Text
    # One stop per row: name, then arrival/departure times and the expected
    # temperature on a second, smaller line -- narrow column width, so times stack under the name rather
    # than sitting in their own sub-columns.
    class StopsList
      include Renderer::Text::DrawingPrimitives
      include Renderer::WaypointIconography

      # @param waypoint_times [Hash] precomputed by
      #   Renderer::Text::WaypointTimes -- built once by
      #   Renderer::Text::Pdf and shared here rather than each content
      #   piece recomputing it.
      def initialize(route:, locale:, waypoint_times:)
        @route = route
        @locale = locale
        @waypoint_times = waypoint_times
      end

      # @return [Float] y position the next section should start at --
      #   unchanged from `top` if this route has no stops to show.
      def draw(pdf, top, x:, width:)
        waypoints = @route.waypoints.to_a.reject(&:routing?)
        return top if waypoints.blank?

        pdf.font_size(11) do
          pdf.text_box(I18n.t('day_plan.stops', locale: @locale), at: [x, top], width: width,
                                                                  height: 14, style: :bold)
        end
        y = top - 18
        icon_size = 8
        detail_line_height = 9
        name_detail_gap = 6
        row_gap = 6
        text_x = x + icon_size + 4
        text_width = width - icon_size - 4

        arrival_abbr = I18n.t('day_plan.arrival_abbr', locale: @locale)
        departure_abbr = I18n.t('day_plan.departure_abbr', locale: @locale)

        # Reference single-line height, measured once (font/size are fixed
        # for the whole list) -- used below to detect whether a given name
        # actually wrapped to 2+ lines, so the extra gap only applies where
        # it's needed rather than padding every row uniformly.
        single_line_height = pdf.font_size(8) do
          pdf.font('DejaVuSans', style: :bold) { pdf.height_of('Ag', width: 1000) }
        end

        waypoints.each do |wp|
          arrival, departure, clock_change = @waypoint_times[wp.id]&.values_at(:arrival, :departure, :clock_change)
          weather = weather_for(wp, arrival || departure)

          detail = [
            arrival && "#{arrival_abbr} #{localized_time(arrival)}",
            departure && "#{departure_abbr} #{localized_time(departure)}",
            clock_change && Renderer::Text::WaypointTimes.clock_change_label(clock_change, locale: @locale),
            weather
          ].compact.join(" \u00B7 ")

          # Measure the name's actual wrapped height first -- a fixed
          # one-line height here was truncating any name that wrapped to
          # two lines (Prawn's default text_box overflow is :truncate, not
          # grow-to-fit). Explicitly switching to the bold font here
          # (rather than passing style: :bold as an option to height_of)
          # guarantees identical metrics to the actual bold text_box draw
          # below.
          name_height = pdf.font_size(8) do
            pdf.font('DejaVuSans', style: :bold) { pdf.height_of(wp.name, width: text_width) }
          end
          wrapped = name_height > single_line_height * 1.4
          gap = wrapped ? name_detail_gap : 0
          block_height = name_height + gap + detail_line_height

          icon_kind = icon_for(wp.waypoint_type)
          icon_color = color_for(wp.waypoint_type)
          icon_y = y - (block_height / 2.0) - (icon_size / 2.0) + 1

          draw_icon(pdf, icon_kind, at: [x, icon_y], size: icon_size, color: icon_color)
          pdf.font_size(8) do
            pdf.text_box(wp.name, at: [text_x, y], width: text_width, height: name_height,
                                  style: :bold, overflow: :expand)
          end
          pdf.fill_color('777777')
          pdf.font_size(7) do
            pdf.text_box(detail, at: [text_x, y - name_height - gap], width: text_width,
                                 height: detail_line_height)
          end
          pdf.fill_color('000000')

          y -= block_height + row_gap
        end

        y
      end

      private

      # From cached estimates only (the route page fetches them), so drawing a
      # PDF never waits on the weather API. Absent when nothing is cached.
      def weather_for(waypoint, time)
        temp_celsius = time && waypoint.cached_temperature(time.hour)
        return nil unless temp_celsius

        # Locale-aware unit (explicit locale: @locale rather than global
        # I18n.locale, since a single Pdf instance may generate multiple
        # locale versions of the same page).
        unit = I18n.t('units.temperature', locale: @locale).to_sym
        abbr = I18n.t('units.temperature_abbr', locale: @locale)
        value = Units::Temperature.new(temp_celsius, units: :celsius).to_units(unit).value.round

        "#{value}#{abbr}"
      end
    end
  end
end
