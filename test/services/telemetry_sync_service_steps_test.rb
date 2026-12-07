# frozen_string_literal: true

require 'test_helper'

class TelemetrySyncServiceStepsTest < ActiveSupport::TestCase
  BASE_DOCUMENT = {
    '_id' => 'ios_steps_2026-12-07T14:03:00Z',
    'timestamp' => '2026-12-07T14:04:00Z',
    'device' => 'ios',
    'start' => '2026-12-07T14:03:00Z',
    'end' => '2026-12-07T14:04:00Z',
    'steps' => 87,
    'distance' => 61.2
  }.freeze

  def steps_message(overrides = {})
    { 'collection' => 'steps', 'document' => BASE_DOCUMENT.merge(overrides) }
  end

  def process(msg)
    TelemetrySyncService.new.send(:process_message, msg)
  end

  test 'a steps message is stored, and a redelivery does not duplicate' do
    process(steps_message)
    process(steps_message)

    assert_equal 1, StepSample.count
  end

  test 'a message without distance is stored' do
    msg = { 'collection' => 'steps', 'document' => BASE_DOCUMENT.except('distance') }
    process(msg)

    assert_nil StepSample.last.distance
  end

  test 'a malformed message raises so the consumer can log and ack it' do
    assert_raises(ActiveRecord::RecordInvalid) { process(steps_message('steps' => 'abc')) }
    assert_equal 0, StepSample.count
  end

  test 'steps messages do not touch telemetry logs' do
    assert_no_difference 'TelemetryLog.count' do
      process(steps_message)
    end
  end
end
