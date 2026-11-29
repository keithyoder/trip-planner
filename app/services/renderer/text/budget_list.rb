# app/services/renderer/text/budget_list.rb
# frozen_string_literal: true

module Renderer
  module Text
    # This route's slice of the trip-wide budget, grouped by category. A
    # simple two-column list rather than a full BudgetItem-per-row table --
    # one line per category, plus a total.
    class BudgetList
      BUDGET_CATEGORY_LABELS = {
        fuel: 'Fuel', lodging: 'Lodging', meals: 'Meals', tolls: 'Tolls',
        ferry: 'Ferry', attractions: 'Attractions', parking: 'Parking', other: 'Other'
      }.freeze

      # @param budget [Budget, nil] Pass a pre-built Budget to share across
      #   multiple days' renderers -- Budget.new(trip) recomputes costs for
      #   the ENTIRE trip, so building one per day when generating a full
      #   multi-day book means redundant whole-trip computation each time.
      def initialize(route:, locale:, budget:, budget_currency:)
        @route = route
        @locale = locale
        @budget = budget
        @budget_currency = budget_currency
      end

      # @return [Float] y position the next section should start at --
      #   unchanged from `top` if this route has no budget line items.
      def draw(pdf, top, x:, width:)
        items = day_budget_items
        return top if items.blank?

        pdf.font_size(11) do
          pdf.text_box(I18n.t('budget.title', locale: @locale), at: [x, top], width: width,
                                                                height: 14, style: :bold)
        end
        y = top - 24
        row_height = 13

        totals = items.group_by(&:category).transform_values do |group|
          group.map { |i| i.amount.exchange_to(@budget_currency) }
               .sum(Money.new(0, @budget_currency))
        end

        totals.each do |category, amount|
          label = translated_budget_category(category)
          amount_str = amount.format

          pdf.font_size(8) do
            pdf.draw_text(label, at: [x, y])
            pdf.draw_text(amount_str, at: [x + width - pdf.width_of(amount_str, size: 8), y])
          end
          y -= row_height
        end

        grand_total = totals.values.sum(Money.new(0, @budget_currency))
        pdf.stroke_color('CCCCCC')
        pdf.line_width(0.5)
        pdf.stroke_line([x, y + 3], [x + width, y + 3])
        pdf.stroke_color('000000')
        y -= 12

        total_str = grand_total.format
        total_label = I18n.t('budget.total', locale: @locale)
        pdf.font_size(9) do
          pdf.draw_text(total_label, at: [x, y], style: :bold)
          pdf.draw_text(total_str, at: [x + width - pdf.width_of(total_str, size: 9, style: :bold), y],
                                   style: :bold)
        end

        y - row_height
      end

      private

      # This route's slice of the trip-wide budget, grouped by category --
      # excluding the route's own starting waypoint, since whatever cost is
      # attached there (e.g. an overnight stay) was already paid the
      # previous day, not this one.
      def day_budget_items
        return [] unless @budget

        excluded_id = @route.waypoint_start&.id
        route_waypoint_ids = @route.waypoints.to_a.map(&:id) - [excluded_id]
        @budget.line_items.select { |item| item.waypoint && route_waypoint_ids.include?(item.waypoint.id) }
      end

      # BUDGET_CATEGORY_LABELS was always English-only (never locale-aware,
      # not a regression). Falls back to that hardcoded label if the
      # budget_categories.* locale key doesn't exist yet.
      def translated_budget_category(category)
        key = category.to_s.downcase
        fallback = BUDGET_CATEGORY_LABELS[category] || category.to_s.capitalize
        I18n.t("budget.categories.#{key}", default: fallback, locale: @locale)
      end
    end
  end
end
