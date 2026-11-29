# app/services/renderer/text/drawing_primitives.rb
# frozen_string_literal: true

module Renderer
  module Text
    # Shared icon-drawing and text-formatting helpers used by several of
    # the Text content pieces (SolarBand, StatsBand, SurfacesList,
    # StopsList). Includers must define @locale; #draw_icon additionally
    # expects the includer to define its own ICON_CODEPOINTS constant
    # (or include Renderer::WaypointIconography, which supplies one) --
    # looked up via self.class so this stays generic across whichever
    # icon set a given piece actually uses.
    module DrawingPrimitives
      # Draws a single icon glyph. `at` is the glyph's baseline-left
      # origin (same convention as Prawn's own draw_text), not a visual
      # center -- callers position it accordingly.
      def draw_icon(pdf, kind, at:, size:, color:)
        char = self.class::ICON_CODEPOINTS[kind]
        return unless char

        pdf.fill_color(color)
        pdf.font(Renderer::WaypointIconography::ICON_FONT) do
          pdf.font_size(size) { pdf.draw_text(char, at: at) }
        end
        pdf.fill_color('000000')
      end

      def format_hours_minutes(duration)
        return nil unless duration

        total_minutes = (duration.to_i / 60.0).ceil
        hours = total_minutes / 60
        minutes = total_minutes % 60

        if hours.positive? && minutes.positive?
          "#{hours}h #{minutes}m"
        elsif hours.positive?
          "#{hours}h"
        else
          "#{minutes}m"
        end
      end

      def formatted_distance_value(distance)
        unit = I18n.t('units.distance', locale: @locale).to_sym
        abbr = I18n.t('units.distance_abbr', locale: @locale)
        "#{distance.to_units(unit).value.round} #{abbr}"
      end

      # Localizes a Time via I18n.l (format: :time) rather than raw Ruby
      # #strftime -- plain #strftime always renders AM/PM and month/day
      # names in English regardless of locale.
      def localized_time(time)
        return nil unless time

        I18n.l(time, format: :time, locale: @locale)
      end

      # Shorthand for the ALL-CAPS band labels (solar/stats bands) --
      # I18n.t + upcase, using the real key rather than a hardcoded string.
      def t_upcase(key)
        I18n.t(key, locale: @locale).upcase
      end
    end
  end
end
