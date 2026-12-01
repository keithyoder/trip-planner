# frozen_string_literal: true

# Navigation for the planner layout: which trip the links point at, and which of
# them is the page being shown.
module PlannerNavHelper
  Link = Data.define(:label, :icon, :path, :active, :data)

  # The trip of the page, otherwise the current one, so the trip links also work
  # on pages that belong to no trip (the trip list, the trip log, a stop).
  # @return [Trip, nil] nil only when there are no trips to link to
  def planner_trip
    return @planner_trip if defined?(@planner_trip)

    @planner_trip = @trip&.persisted? ? @trip : Landing::CurrentTrip.find
  end

  # The links shown directly: the header on wide screens, the tab bar on phones.
  def planner_primary_links
    trip = planner_trip
    [
      (planner_link(:overview, 'bi-map', trip_path(trip)) if trip),
      (planner_link(:routes, 'bi-signpost-split', trip_routes_path(trip)) if trip),
      planner_link(:trip_log, 'bi-clock-history', trip_logs_path)
    ].compact
  end

  # Everything behind "More".
  def planner_more_links
    trip = planner_trip
    links = []
    if trip
      links.push(planner_link(:waypoints, 'bi-geo-alt', trip_waypoints_path(trip)),
                 planner_link(:budget, 'bi-wallet2', trip_budget_path(trip)),
                 planner_link(:currencies, 'bi-currency-exchange', currencies_trip_path(trip)))
    end
    # A full page load: the dashboard has its own layout and styles.
    links.push(planner_link(:live, 'bi-broadcast', dashboard_path, data: { turbo: false }),
               planner_link(:all_trips, 'bi-suitcase-lg', trips_path))
  end

  def planner_more_active?
    planner_more_links.any?(&:active)
  end

  private

  def planner_link(key, icon, path, data: {})
    Link.new(label: t("planner.nav.#{key}"), icon: icon, path: path, active: planner_section == key, data: data)
  end

  def planner_section
    case controller_name
    when 'trips' then planner_trips_section
    when 'routes', 'overpass' then :routes
    when 'trip_logs', 'stops', 'expenses' then :trip_log
    when 'waypoints' then :waypoints
    when 'budgets' then :budget
    end
  end

  def planner_trips_section
    case action_name
    when 'show', 'edit', 'update' then :overview
    when 'currencies' then :currencies
    else :all_trips
    end
  end
end
