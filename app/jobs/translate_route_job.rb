# frozen_string_literal: true

# app/jobs/translate_route_job.rb
class TranslateRouteJob < ApplicationJob
  queue_as :default

  TARGET_LOCALES = %w[es pt].freeze

  def perform(route_id)
    route = Route.find(route_id)

    translated = DayPlanTranslator.new(route, source_locale: :en).translate
    Rails.logger.info(
      "[TranslateRouteJob] Route ##{route.id}: #{translated ? 'translated' : 'skipped (no EN notes)'}"
    )

    clear_stale_translations(route)
  end

  private

  # A waypoint with no English source must not keep orphaned es/pt notes from an
  # English note that was later removed or never existed.
  def clear_stale_translations(route)
    route.waypoints.each do |waypoint|
      next if waypoint.notes&.dig('en').present?

      stale_locales = TARGET_LOCALES.select { |loc| waypoint.notes&.dig(loc).present? }
      next if stale_locales.empty?

      waypoint.update!(notes: waypoint.notes.except(*stale_locales))
      Rails.logger.info(
        "[TranslateRouteJob] ##{waypoint.id} #{waypoint.name}: " \
        "cleared stale #{stale_locales.join(', ')} (no EN source)"
      )
    end
  end
end
