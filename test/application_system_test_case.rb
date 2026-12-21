# frozen_string_literal: true

require 'test_helper'

# A chromedriver found on PATH (e.g. a Homebrew cask) takes precedence over the
# one Selenium Manager downloads to match the installed Chrome, and a stale one
# fails with "only supports Chrome version N". CHROMEDRIVER_PATH pins a specific
# binary when that happens; unset, Selenium picks the driver itself.
Selenium::WebDriver::Chrome::Service.driver_path = ENV.fetch('CHROMEDRIVER_PATH') if ENV['CHROMEDRIVER_PATH']

# Chrome 158 rejects the "*" origin that Capybara 3.40 sends when it resets the
# browser between tests, so every browser test errors in teardown. Clearing all
# cookies is enough here: the only thing kept in local storage is the home-screen
# app's last page, which an ordinary browser ignores (its test clears it itself).
# Delete this once a Capybara release fixes
# https://github.com/teamcapybara/capybara/issues/2865
module ChromeWildcardOriginWorkaround
  private

  def execute_cdp(cmd, params = {})
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError
    raise unless cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

    super('Network.clearBrowserCookies')
  end
end

# Capybara only loads its Chrome code with the driver, and the module has to be
# patched before a driver is extended with it.
require 'capybara/selenium/driver'
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeWildcardOriginWorkaround)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
