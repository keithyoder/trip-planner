# app/services/renderer/text/surfaces_list.rb
# frozen_string_literal: true

module Renderer
  module Text
    # Simple list, one surface type per row: colored name (water = blue,
    # asphalt/paved = near-black, unpaved/gravel/dirt = brown, unknown =
    # gray -- see Renderer::SurfaceStyling) with percent and distance
    # below in smaller gray text.
    class SurfacesList
      include Renderer::Text::DrawingPrimitives

      def initialize(route:, locale:)
        @route = route
        @locale = locale
      end

      # @return [Float] y position the next section should start at --
      #   unchanged from `top` if there's no significant surface variety
      #   to show (draw_boxed_section in Pdf uses this to skip drawing an
      #   empty box).
      def draw(pdf, top, x:, width:)
        surfaces = @route.significant_surfaces
        return top if surfaces.blank? || surfaces.size <= 1

        pdf.font_size(11) do
          pdf.text_box(I18n.t('day_plan.surfaces', locale: @locale), at: [x, top], width: width,
                                                                     height: 14, style: :bold)
        end
        y = top - 18
        row_height = 18

        surfaces.each do |s|
          color = Renderer::SurfaceStyling.color_for(s.surface_type)
          name = translated_surface_name(s.surface_type)
          detail = "#{s.percent.round}% \u00B7 #{formatted_distance_value(s.distance)}"

          pdf.fill_color(color)
          pdf.font_size(7) { pdf.text_box(name, at: [x, y], width: width, height: 10, style: :bold) }
          pdf.fill_color('777777')
          pdf.font_size(6) { pdf.text_box(detail, at: [x, y - 9], width: width, height: 9) }

          y -= row_height
        end

        pdf.fill_color('000000')
        y
      end

      private

      # Translates a surface_type (e.g. :paving_stones) via a
      # surface_types.* locale key -- falls back to the humanized English
      # value if that key doesn't exist yet in your locale files, so this
      # never breaks even before you've added translations.
      def translated_surface_name(surface_type)
        key = surface_type.to_s.downcase
        fallback = key.tr('_', ' ').capitalize
        I18n.t("surface_types.#{key}", default: fallback, locale: @locale)
      end
    end
  end
end
