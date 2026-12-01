# frozen_string_literal: true

require 'test_helper'

# Every planner page starts with the same header, and the layout shows messages.
class PageHeaderTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip = trips(:one)
  end

  test 'each page has one header with a title' do
    [trips_path, new_trip_path, trip_path(@trip), edit_trip_path(@trip), currencies_trip_path(@trip),
     trip_routes_path(@trip), new_trip_route_path(@trip), trip_waypoints_path(@trip),
     new_trip_waypoint_path(@trip), trip_budget_path(@trip), trip_logs_path].each do |path|
      with_fixed_exchange_rates { get path }

      assert_response :success, path
      assert_select '.page-header', 1, path
      assert_select 'h1', 1, path
      # Only the header: some page bodies still lack translations of their own.
      assert_select '.page-header .translation_missing', 0, path
      assert_no_match(/translation missing/i, css_select('.page-header').to_s, path)
    end
  end

  test 'the trip log is translated in every language' do
    I18n.available_locales.each do |locale|
      cookies[:locale] = locale.to_s

      get trip_logs_path

      assert_select '.translation_missing', 0, locale
      assert_select '.card .text-muted', I18n.t('trip_logs.index.max_speed', locale: locale)
    end
  end

  test 'the trip page offers to start and to edit the trip, with no menu for one item' do
    get trip_path(@trip)

    assert_select '.page-header-actions form[action=?] button', trip_path(@trip), /Start Trip/
    assert_select '.page-header-actions > a[href=?]', edit_trip_path(@trip)
    assert_select '.page-header .dropdown', 0
  end

  test 'a message shows once, on any page' do
    patch trip_url(@trip), params: { trip: { name: 'Renamed' } }
    follow_redirect!

    assert_select '.alert-success', count: 1, text: /Trip was successfully updated/
  end

  test 'changing the language shows no message' do
    post locale_path(locale: 'pt'), headers: { 'HTTP_REFERER' => trips_url }
    follow_redirect!

    assert_select '.alert', 0
  end

  private

  # The real bank reads a cached rates file, or calls the API when there is none.
  def with_fixed_exchange_rates
    original = Money.default_bank
    bank = Money::Bank::VariableExchange.new
    def bank.rates_timestamp = nil
    Money.default_bank = bank
    yield
  ensure
    Money.default_bank = original
  end
end
