# frozen_string_literal: true

require 'test_helper'

# The live view's bar: the way back depends on who is looking.
class DashboardTopBarTest < ActionDispatch::IntegrationTest
  setup { cookies[:locale] = 'en' }

  test 'an admin can go to the days or to the trip, and change language' do
    sign_in users(:keith)
    get dashboard_path

    assert_select '.dashboard-bar a[href=?]', follow_path, /Days/
    assert_select '.dashboard-bar a[href=?]', trip_path(Landing::CurrentTrip.find), /Trip/
    assert_select '.dashboard-bar-lang button', 3
    assert_select '.dashboard-bar-lang button[aria-pressed=true]', 'EN'
  end

  test 'it carries the site name and the home screen icon' do
    sign_in users(:watcher)
    get dashboard_path

    assert_select 'title', 'Aqui no meu mocó'
    assert_select '.dashboard-bar-title', 'Aqui no meu mocó'
    assert_select 'link[rel=apple-touch-icon][href=?]', '/apple-touch-icon.png'
    assert_operator Rails.public_path.join('apple-touch-icon.png').size, :>, 0
  end

  test 'everyone gets the keep-screen-on switch' do
    sign_in users(:watcher)
    get dashboard_path

    assert_select 'button#recenter[hidden][aria-label=?]', 'Back to the current position'
    assert_select '#wake-lock[hidden] button[aria-pressed=false][aria-label=?]', 'Keep screen on'
    assert_select '.translation_missing', 0
  end

  test 'a viewer gets no link to the planner' do
    sign_in users(:watcher)
    get dashboard_path

    assert_select '.dashboard-bar a[href=?]', follow_path
    assert_select '.dashboard-bar a[href^="/trips"]', 0
  end
end
