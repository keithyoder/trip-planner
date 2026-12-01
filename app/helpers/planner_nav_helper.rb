# frozen_string_literal: true

# Navigation for the planner layout: which trip the links point at, and which of
# them is the page being shown.
module PlannerNavHelper
  Link = Data.define(:label, :icon, :path, :active, :data)

  # The trip this page belongs to, which the header names.
  # @return [Trip, nil] nil on the trip list, a new trip, the trip log and a stop
  def planner_page_trip
    @trip if @trip&.persisted?
  end

  # The trip the links point at: the page's own, otherwise the current one, so
  # the trip log and a stop can still reach it. The trip list and a new trip are
  # about choosing a trip, so they link to none.
  # @return [Trip, nil]
  def planner_trip
    return @planner_trip if defined?(@planner_trip)

    @planner_trip = planner_page_trip || (Landing::CurrentTrip.find unless planner_section == :all_trips)
  end

  # The links shown directly: the header on wide screens, the tab bar on phones.
  def planner_primary_links
    trip = planner_trip
    links = [
      (planner_link(:overview, 'bi-map', trip_path(trip)) if trip),
      (planner_link(:routes, 'bi-signpost-split', trip_routes_path(trip)) if trip),
      planner_link(:trip_log, 'bi-clock-history', trip_logs_path)
    ].compact
    # A menu holding a single link only hides it.
    planner_secondary_links.one? ? links + planner_secondary_links : links
  end

  # The links behind "More". Empty when there is only one, which is shown directly.
  def planner_more_links
    planner_secondary_links.one? ? [] : planner_secondary_links
  end

  def planner_more_active?
    planner_more_links.any?(&:active)
  end

  private

  # There is no link to the trip list: the header's mocó goes there.
  def planner_secondary_links
    @planner_secondary_links ||= begin
      trip = planner_trip
      links = []
      if trip
        links.push(planner_link(:waypoints, 'bi-geo-alt', trip_waypoints_path(trip)),
                   planner_link(:budget, 'bi-wallet2', trip_budget_path(trip)),
                   planner_link(:currencies, 'bi-currency-exchange', currencies_trip_path(trip)))
      end
      # A full page load: the dashboard has its own layout and styles.
      links << planner_link(:live, 'bi-broadcast', dashboard_path, data: { turbo: false })
    end
  end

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
