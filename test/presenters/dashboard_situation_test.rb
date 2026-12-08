# frozen_string_literal: true

require 'test_helper'

class DashboardSituationTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 12, 8, 2, 20)

  def phone(activity)
    TelemetryLog.new(timestamp: NOW, data: { 'device' => 'keith', 'ios_activity' => activity })
  end

  def car(speed, at: NOW)
    TelemetryLog.new(timestamp: at, data: { 'device' => 'pi', 'gps_speed' => speed })
  end

  test 'phone driving with no car log is a taxi' do
    assert_equal :taxi, Dashboard::Situation.for(phone('automotive'), nil)
  end

  test 'phone driving while the car is parked is a taxi' do
    assert_equal :taxi, Dashboard::Situation.for(phone('automotive'), car(0.2))
  end

  test 'phone driving while the car moves at the same time is us driving' do
    assert_equal :driving, Dashboard::Situation.for(phone('automotive'), car(18.0))
  end

  test 'a moving car log from long before or after does not count' do
    assert_equal :taxi, Dashboard::Situation.for(phone('automotive'), car(18.0, at: NOW - 10.minutes))
    assert_equal :taxi, Dashboard::Situation.for(phone('automotive'), car(18.0, at: NOW + 10.minutes))
  end

  test 'a Pi log without a speed does not count as moving' do
    assert_equal :taxi, Dashboard::Situation.for(phone('automotive'),
                                                 TelemetryLog.new(timestamp: NOW, data: { 'device' => 'pi' }))
  end

  test 'walking, running and cycling are on foot, whatever the car does' do
    %w[walking running cycling].each do |mode|
      assert_equal :on_foot, Dashboard::Situation.for(phone(mode), car(18.0))
    end
  end

  test 'stationary, unknown and missing activity say nothing' do
    [phone('stationary'), phone('unknown'), phone(nil), nil].each do |log|
      assert_nil Dashboard::Situation.for(log, car(18.0))
    end
  end
end
