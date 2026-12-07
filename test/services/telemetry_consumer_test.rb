# frozen_string_literal: true

require 'test_helper'

# Exercises the message path without RabbitMQ: a stub channel records acks.
class TelemetryConsumerTest < ActiveSupport::TestCase
  FakeChannel = Struct.new(:acked, :nacked) do
    def ack(tag) = acked << tag
    def nack(tag, *) = nacked << tag
  end
  Delivery = Struct.new(:delivery_tag, :redelivered)

  setup do
    @handled = []
    @channel = FakeChannel.new([], [])
    @consumer = TelemetryRabbitMQConsumer.new { |message| @handled << message }
    @consumer.instance_variable_set(:@channel, @channel)
  end

  def deliver(payload, tag: 1, redelivered: false)
    @consumer.send(:process_message_with_ack, Delivery.new(tag, redelivered), payload)
  end

  # A consumer whose handler raises `error`, with the retry sleep skipped.
  def failing_consumer(error)
    consumer = TelemetryRabbitMQConsumer.new { raise error }
    consumer.instance_variable_set(:@channel, @channel)
    consumer.define_singleton_method(:sleep) { |_| nil }
    consumer
  end

  def deliver_to(consumer, redelivered: false)
    consumer.send(:process_message_with_ack, Delivery.new(7, redelivered),
                  { collection: 'logs', document: {} }.to_json)
  end

  test 'a transient error is requeued every time, even when redelivered' do
    consumer = failing_consumer(ActiveRecord::ConnectionNotEstablished.new('db down'))
    deliver_to(consumer)
    deliver_to(consumer, redelivered: true)

    assert_equal [7, 7], @channel.nacked
    assert_empty @channel.acked
  end

  test 'an unexpected error is requeued once, then dropped on redelivery' do
    consumer = failing_consumer(NoMethodError.new('bug'))
    deliver_to(consumer)

    assert_equal [7], @channel.nacked
    assert_empty @channel.acked

    deliver_to(consumer, redelivered: true)

    assert_equal [7], @channel.nacked
    assert_equal [7], @channel.acked
  end

  test 'RecordInvalid is acked, not requeued' do
    consumer = failing_consumer(ActiveRecord::RecordInvalid.new(StepSample.new))
    deliver_to(consumer)

    assert_equal [7], @channel.acked
    assert_empty @channel.nacked
  end

  test 'a valid message reaches the handler and is acked' do
    deliver({ collection: 'logs', document: { _id: 'a' } }.to_json)

    assert_equal 1, @handled.size
    assert_equal [1], @channel.acked
  end

  test 'bad envelopes and bad JSON are acked, never handled or requeued' do
    deliver('not json', tag: 1)
    deliver({ document: {} }.to_json, tag: 2)
    deliver({ collection: 'steps' }.to_json, tag: 3)
    deliver({ collection: 'steps', document: 'x' }.to_json, tag: 4)

    assert_empty @handled
    assert_equal [1, 2, 3, 4], @channel.acked
    assert_empty @channel.nacked
  end
end
