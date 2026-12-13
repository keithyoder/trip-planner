# frozen_string_literal: true

require 'test_helper'

class DashboardFuelTest < ActionDispatch::IntegrationTest
  test 'the gauge renders in every language, with the add link for admins only' do
    Fuel::FillUp.create!(filled_at: 1.hour.ago, litres: 40)

    { keith: 1, watcher: 0 }.each do |user, links|
      sign_in users(user)
      %w[en pt es].each do |locale|
        cookies[:locale] = locale
        get dashboard_fuel_path

        assert_response :success
        assert_select 'summary .fuel-chip'
        assert_select '.fuel-centre strong', /≈/
        assert_select 'a.fuel-add', links
        assert_no_match(/translation.missing/i, response.body)
      end
    end
  end

  test 'says so when no full tank has been logged' do
    Fuel::FillUp.delete_all
    cookies[:locale] = 'en'
    sign_in users(:keith)

    get dashboard_fuel_path

    assert_select '.fuel-centre span', 'no full tank yet'
  end

  test 'needs a sign-in' do
    get dashboard_fuel_path

    assert_response :redirect
  end
end
