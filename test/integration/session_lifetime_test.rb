# frozen_string_literal: true

require 'test_helper'

class SessionLifetimeTest < ActionDispatch::IntegrationTest
  test 'the login outlives the browser, for 30 days from the last visit' do
    sign_in users(:watcher)

    [0, 20, 40].each do |days_later|
      travel_to(days_later.days.from_now) do
        get follow_path
        assert_response :success

        cookie = Array(response.headers['set-cookie']).join("\n")[/_road_trip_session=[^\n]*/]
        expires = Time.zone.parse(cookie[/expires=([^;]+)/i, 1])
        assert_in_delta 30.days.from_now.to_i, expires.to_i, 60
      end
    end
  end

  test 'a removed user is signed out on the next request' do
    sign_in users(:watcher)
    get follow_path
    users(:watcher).destroy!

    get follow_path
    assert_redirected_to new_user_session_path
  end
end
