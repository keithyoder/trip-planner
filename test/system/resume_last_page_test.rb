# frozen_string_literal: true

require 'application_system_test_case'

# Saved to the home screen, the site reopens on the page last seen.
class ResumeLastPageTest < ApplicationSystemTestCase
  # The browser is reused between tests and its reset leaves web storage alone.
  setup do
    visit '/'
    page.execute_script('localStorage.clear(); sessionStorage.clear()')
  end

  # What iOS tells a page opened from a home-screen icon.
  def open_as_home_screen_app
    @script = page.driver.browser.execute_cdp(
      'Page.addScriptToEvaluateOnNewDocument',
      source: "Object.defineProperty(navigator, 'standalone', { get: () => true })"
    )
  end

  def stop_being_an_app
    page.driver.browser.execute_cdp('Page.removeScriptToEvaluateOnNewDocument', identifier: @script['identifier'])
  end

  # A closed app loses its session storage and starts again from the saved address.
  def relaunch
    page.execute_script('sessionStorage.clear()')
    visit '/'
  end

  test 'a relaunch goes back to the last page, but moving around inside the app does not' do
    open_as_home_screen_app
    visit '/?seen=1'
    relaunch
    assert_current_path '/?seen=1'

    visit '/'
    assert_current_path '/'

    # The login page is never the one gone back to.
    visit '/?seen=2'
    visit '/login'
    relaunch
    assert_current_path '/?seen=2'
  ensure
    stop_being_an_app
  end

  test 'an ordinary browser stays where it was sent' do
    visit '/?seen=1'
    page.execute_script("localStorage.setItem('lastPage', '/?seen=1')")
    relaunch
    assert_current_path '/'
  end
end
