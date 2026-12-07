# frozen_string_literal: true

require 'test_helper'

class StepSampleTest < ActiveSupport::TestCase
  def document(overrides = {})
    {
      '_id' => 'ios_steps_2026-12-07T14:03:00Z',
      'timestamp' => '2026-12-07T14:04:00Z',
      'device' => 'ios',
      'start' => '2026-12-07T14:03:00Z',
      'end' => '2026-12-07T14:04:00Z',
      'steps' => 87,
      'distance' => 61.2
    }.merge(overrides)
  end

  test 'inserts a sample with real datetimes' do
    sample = StepSample.record!(document)

    assert_equal 'ios_steps_2026-12-07T14:03:00Z', sample.external_id
    assert_equal Time.utc(2026, 12, 7, 14, 3), sample.started_at
    assert_equal Time.utc(2026, 12, 7, 14, 4), sample.ended_at
    assert_equal 87, sample.steps
    assert_in_delta 61.2, sample.distance
  end

  test 'redelivery of the same id does not duplicate, and the latest steps win' do
    StepSample.record!(document)

    assert_no_difference 'StepSample.count' do
      StepSample.record!(document)
      StepSample.record!(document('steps' => 90))
    end
    assert_equal 90, StepSample.find_by!(external_id: document['_id']).steps
  end

  test 'distance is optional' do
    sample = StepSample.record!(document.except('distance'))

    assert_nil sample.distance
  end

  test 'a long interval after suspension is accepted' do
    sample = StepSample.record!(document('start' => '2026-12-01T10:00:00Z'))

    assert_equal 6, (sample.ended_at.to_date - sample.started_at.to_date)
  end

  test 'malformed documents are rejected and nothing is saved' do
    [
      document.except('steps'),
      document('steps' => 'many'),
      document('steps' => 87.5),
      document('steps' => -1),
      document.except('start'),
      document.except('end'),
      document('start' => 'not a time'),
      document('start' => 12_345),
      document('end' => '2026-12-07T14:02:00Z'),
      document.except('_id')
    ].each do |bad|
      assert_raises(ActiveRecord::RecordInvalid, bad.inspect) { StepSample.record!(bad) }
    end
    assert_equal 0, StepSample.count
  end
end
