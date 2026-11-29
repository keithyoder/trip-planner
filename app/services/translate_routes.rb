# frozen_string_literal: true

# app/services/translate_routes.rb
#
# Enqueues a TranslateRouteJob for each of the given routes.
# Reports any route ids that couldn't be found.
#
# == Console
#
#   TranslateRoutes.new([2]).call
#   TranslateRoutes.new(Route.where(trip_id: 5).pluck(:id)).call
#
class TranslateRoutes
  def initialize(route_ids)
    @route_ids = Array(route_ids)
  end

  def call
    routes  = Route.where(id: @route_ids).includes(:waypoint_start).sort_by { |r| r.waypoint_start.sequence }
    missing = @route_ids - routes.map(&:id)
    puts "Missing route ids: #{missing}" if missing.any?

    puts "Enqueuing translation of #{routes.size} routes: #{routes.map(&:id).join(', ')}..."

    routes.each { |route| TranslateRouteJob.perform_later(route.id) }

    routes.size
  end
end
