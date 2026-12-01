# frozen_string_literal: true

require 'test_helper'

# Every admin page shares one layout: the same header, tab bar and links.
class PlannerLayoutTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:keith)
    @trip = trips(:one)
    cookies[:locale] = 'en'
  end

  test 'the trip pages and the trip log share the navigation' do
    [trip_path(@trip), trip_routes_path(@trip), trip_waypoints_path(@trip), trip_budget_path(@trip),
     currencies_trip_path(@trip), trip_logs_path].each do |path|
      get path

      assert_response :success, path
      assert_select 'header.planner-header', 1, path
      assert_select 'nav.planner-tabs .planner-tab', 4, path
      assert_select '.planner-actions .planner-lang-btn', 3, path
      assert_select 'nav.planner-tabs form[action=?]', destroy_user_session_path, 1, path
      assert_select '.locale-switcher-container', 0, path
    end
  end

  test 'the trip log is a direct link on every page, and the mocó leads to the trip list' do
    [trip_path(@trip), trip_waypoints_path(@trip), trips_path, new_trip_path, trip_logs_path].each do |path|
      get path

      assert_select 'nav.planner-nav > a[href=?]', trip_logs_path, 1, path
      assert_select 'nav.planner-tabs > a[href=?]', trip_logs_path, 1, path
      assert_select '.dropdown-menu a[href=?]', trip_logs_path, 0, path
      assert_select '.dropdown-menu a[href=?]', trips_path, 0, path
      assert_select 'a.planner-brand[href=?]', trips_path, 1, path
    end
  end

  test 'a single extra link is shown directly instead of behind More' do
    get trips_path

    assert_select 'nav.planner-nav > a[href=?]', dashboard_path
    assert_select 'nav.planner-nav .dropdown', 0
    assert_select 'nav.planner-tabs > a[href=?]', dashboard_path
    # On phones More stays for the language and sign-out.
    assert_select 'nav.planner-tabs .dropdown-menu .planner-lang-btn', 3
    assert_select 'nav.planner-tabs .dropdown-divider', 0
  end

  test 'marks the page being shown' do
    get trip_routes_path(@trip)

    assert_select 'nav.planner-tabs a[aria-current=page][href=?]', trip_routes_path(@trip)
    assert_select 'nav.planner-tabs [aria-current=page]', 1
  end

  test 'marks More when the page is behind it' do
    get trip_waypoints_path(@trip)

    assert_select 'nav.planner-tabs button.is-active', 1
    assert_select 'nav.planner-tabs .dropdown-item[aria-current=page][href=?]', trip_waypoints_path(@trip)
  end

  test 'the trip log names no trip but links to the current one' do
    @trip.update_columns(status: Trip.statuses[:in_progress])

    get trip_logs_path

    assert_select 'nav.planner-tabs a[href=?]', trip_routes_path(@trip)
    assert_select 'a.planner-trip', 0
    assert_select 'span.planner-trip', 'Aqui no meu mocó'
  end

  test 'the trip list and a new trip name and link to no trip' do
    [trips_path, new_trip_path].each do |path|
      get path

      assert_response :success, path
      assert_select 'span.planner-trip', 'Aqui no meu mocó'
      assert_select 'nav.planner-tabs .planner-tab', 3, path
      assert_select 'a[href=?]', trip_routes_path(@trip), 0, path
      assert_select 'a[href=?]', trip_budget_path(@trip), 0, path
    end
  end

  test 'with no trips, leaves out the trip links' do
    Trip.destroy_all

    get trips_path

    assert_response :success
    assert_select 'nav.planner-tabs .planner-tab', 3
    assert_select 'a.planner-trip', 0
  end
end
