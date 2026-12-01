# frozen_string_literal: true

require 'test_helper'

# The humidity labels once vanished because a later `weather.humidity` string in
# the locale files silently replaced the whole group.
class WeatherLabelsTest < ActiveSupport::TestCase
  test 'every humidity band has a label in every language' do
    I18n.available_locales.each do |locale|
      [10, 35, 50, 70, 80, 95].each do |percent|
        result = Weather::Result.new(temp_min: nil, temp_max: nil, source: :climate_normal, humidity_pct: percent)

        label = I18n.with_locale(locale) { result.humidity_label }

        assert_no_match(/translation missing/i, label, "#{locale} at #{percent}%")
      end
    end
  end
end
