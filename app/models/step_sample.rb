# frozen_string_literal: true

# == Schema Information
#
# Table name: step_samples
#
#  id          :bigint           not null, primary key
#  device      :string
#  distance    :float
#  ended_at    :datetime         not null
#  started_at  :datetime         not null
#  steps       :integer          not null
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#  external_id :string           not null
#
# A step-count delta for [started_at, ended_at], published by the iOS app. The
# interval is usually a minute but can span days after the app was suspended, so
# never assume a fixed length. Distance is in metres and optional.
class StepSample < ApplicationRecord
  validates :external_id, presence: true, uniqueness: true
  validates :started_at, :ended_at, presence: true
  validates :steps, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :distance, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :ended_at_not_before_started_at

  # Upserts a sample from a queue message's `document`. The app resends the same
  # `_id` on retry, and the latest values win. Raises ActiveRecord::RecordInvalid
  # for a malformed document, which the consumer logs and acks.
  def self.record!(document)
    sample = find_or_initialize_by(external_id: document['_id'].to_s)
    sample.assign_attributes(
      device: document['device'],
      started_at: parse_time(document['start']),
      ended_at: parse_time(document['end']),
      steps: document['steps'],
      distance: document['distance']
    )
    sample.save!
    sample
  end

  # Unlike TelemetrySyncService#parse_timestamp this does not fall back to "now":
  # a step interval with a guessed time would be silently wrong, so a bad value
  # becomes nil and fails the presence validation.
  def self.parse_time(value)
    return unless value.is_a?(String)

    Time.zone.parse(value)
  rescue ArgumentError
    nil
  end

  private

  def ended_at_not_before_started_at
    return if started_at.blank? || ended_at.blank? || ended_at >= started_at

    errors.add(:ended_at, 'must not be before started_at')
  end
end
