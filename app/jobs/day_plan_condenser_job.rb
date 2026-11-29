# frozen_string_literal: true

# app/jobs/day_plan_condenser_job.rb
#
# Runs DayPlanCondenser for one route outside the caller's request, since the
# condenser may need several API calls to get under its word target.
class DayPlanCondenserJob < ApplicationJob
  queue_as :default

  def perform(route_id, source_locale: 'en', target_words: DayPlanCondenser::DEFAULT_TARGET_WORDS)
    route = Route.find(route_id)

    condensed = DayPlanCondenser.new(
      route,
      source_locale: source_locale,
      target_words: target_words
    ).condense

    Rails.logger.info(
      "[DayPlanCondenserJob] Route ##{route.id}: #{condensed ? 'condensed' : 'skipped'}"
    )
  end
end
