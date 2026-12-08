# frozen_string_literal: true

require 'test_helper'

# Stops are found between two trip logs of the same calendar day. That day is the
# one where we were, not the UTC one.
class StopsDetectorTest < ActiveSupport::TestCase
  include LandingTripHelpers
  include ClassMethodStubbing

  # 21:00-22:00 and 22:30-23:30 on Dec 7 in Recife (UTC-3), which is Dec 8 in UTC.
  EVENING = Time.utc(2026, 12, 8, 0, 0)

  setup do
    add_log(EVENING)
    add_log(EVENING + 90.minutes)
  end

  test 'two evening drives in Recife make a stop on their local day' do
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'America/Recife' }) do
      stops = Stops::Detector.new.detect_for_date(Date.new(2026, 12, 7))

      assert_equal 1, stops.size
      assert_equal EVENING + 1.hour, stops.first.start_time
      assert_equal EVENING + 90.minutes, stops.first.end_time
    end
  end

  test 'the same drives are not on Dec 7 when days are read in UTC' do
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'UTC' }) do
      assert_empty Stops::Detector.new.detect_for_date(Date.new(2026, 12, 7))
      assert_equal 1, Stops::Detector.new.detect_for_date(Date.new(2026, 12, 8)).size
    end
  end

  test 'redetect moves the end of an existing stop instead of duplicating it' do
    Stop.create!(start_time: EVENING + 1.hour, end_time: EVENING + 70.minutes,
                 geom: LandingTripHelpers::FACTORY.point(-46.6, -23.5))

    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'America/Recife' }) do
      result = Stops::Detector.new.redetect_for_date(Date.new(2026, 12, 7))

      assert_empty result[:created]
      assert_equal [EVENING + 90.minutes], result[:updated].map(&:end_time)
      assert_equal 1, Stop.count
    end
  end

  test 'redetect uses the same local day' do
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'America/Recife' }) do
      result = Stops::Detector.new.redetect_for_date(Date.new(2026, 12, 7))

      assert_equal 1, result[:created].size
    end
  end
end
