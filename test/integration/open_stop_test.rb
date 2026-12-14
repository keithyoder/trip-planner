# frozen_string_literal: true

require 'test_helper'

class OpenStopTest < ActionDispatch::IntegrationTest
  test 'a stop we are still at can be opened and filled in' do
    sign_in users(:keith)
    stop = Stop.create!(start_time: Time.utc(2026, 12, 13, 12),
                        geom: RGeo::Geographic.spherical_factory(srid: 4326).point(-34.9, -8.05))

    get edit_stop_path(stop)
    assert_response :success
    assert_match 'Still here', response.body

    patch stop_path(stop), params: { stop: { name: 'Lunch', stop_type: 'meal' } }
    assert_equal ['Lunch', nil], [stop.reload.name, stop.end_time]
  end
end
