# frozen_string_literal: true

# app/jobs/generate_day_plan_job.rb
class GenerateDayPlanJob < ApplicationJob
  queue_as :default

  def perform(route_id)
    route = Route.includes(:route_sequence, :waypoint_start, :waypoint_end).find(route_id)

    # Preload boundaries without geom on start/end waypoints
    ActiveRecord::Associations::Preloader.new(
      records: [route.waypoint_start, route.waypoint_end],
      associations: :boundaries,
      scope: Boundary.without_geom
    ).call

    # Load only this route's waypoints (scoped by sequence range),
    # preloading boundaries without geom to avoid loading large multipolygons.
    route_waypoints = route.waypoints.order(:sequence).to_a
    ActiveRecord::Associations::Preloader.new(
      records: route_waypoints,
      associations: :boundaries,
      scope: Boundary.without_geom
    ).call

    result = DayPlanGenerator.new(route).generate

    route.update!(
      day_plan: result,
      day_plan_status: 'complete'
    )

    broadcast_update(route)
  rescue DayPlanGenerator::GenerationError => e
    Rails.logger.error "[GenerateDayPlanJob] Generation failed for route #{route_id}: #{e.message}"
    route&.update!(day_plan_status: 'failed')
    broadcast_update(route) if route
  rescue ActiveRecord::RecordNotFound => e
    Rails.logger.error "[GenerateDayPlanJob] Route not found: #{e.message}"
  end

  private

  def broadcast_update(route)
    Turbo::StreamsChannel.broadcast_replace_to(
      "route_#{route.id}_day_plan",
      target: 'day-plan-content',
      partial: 'routes/day_plan',
      locals: { route: route }
    )
  end
end
