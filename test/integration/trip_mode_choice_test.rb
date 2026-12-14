# frozen_string_literal: true

require 'test_helper'

class TripModeChoiceTest < ActionDispatch::IntegrationTest
  setup do
    @trip = TripLog.create!(start_time: Time.utc(2026, 12, 14, 12), end_time: Time.utc(2026, 12, 14, 13), data: {},
                            geom: TripLog.build_linestring([[-34.9, -8.0], [-34.9, -8.1]]))
    sign_in users(:keith)
  end

  test 'a trip can be said to be a train, and put back' do
    patch trip_log_path(@trip), params: { trip_log: { chosen_mode: 'train' } }
    assert_redirected_to trip_logs_path(date: '2026-12-14')
    assert_equal 'train', @trip.reload.travel_mode

    patch trip_log_path(@trip), params: { trip_log: { chosen_mode: '' } }
    assert_nil @trip.reload.chosen_mode

    get trip_logs_path(date: '2026-12-14')
    assert_select '#trip-log-map[data-modes]'
    assert_select '.translation_missing', 0
  end

  test 'a viewer cannot' do
    sign_in users(:watcher)
    patch trip_log_path(@trip), params: { trip_log: { chosen_mode: 'train' } }

    assert_nil @trip.reload.chosen_mode
  end
end
