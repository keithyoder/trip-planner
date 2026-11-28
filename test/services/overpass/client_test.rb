# frozen_string_literal: true

require 'test_helper'

class Overpass
  class ClientTest < ActiveSupport::TestCase
    Response = Struct.new(:code, :body)

    # Replaces the network and the clock: each request takes the next canned
    # reply, and waits are recorded instead of slept.
    class FakeClient < Overpass::Client
      attr_reader :waits, :requests

      def initialize(*replies)
        super()
        @replies = replies
        @waits = []
        @requests = 0
      end

      private

      def post(_overpass_ql)
        @requests += 1
        reply = @replies.shift
        raise reply if reply.is_a?(Exception)

        reply
      end

      def sleep(seconds)
        @waits << seconds
      end
    end

    def ok(body = '{"elements":[]}')
      Response.new('200', body.b)
    end

    def busy(code = '502')
      Response.new(code, 'at capacity')
    end

    test 'returns the decoded response with UTF-8 strings' do
      client = FakeClient.new(ok('{"elements":[{"tags":{"name":"São João"}}]}'))

      assert_equal 'São João', client.query('q')['elements'].first.dig('tags', 'name')
    end

    test 'retries a busy server with increasing waits' do
      client = FakeClient.new(busy('429'), busy('504'), ok)

      assert_equal({ 'elements' => [] }, client.query('q'))
      assert_equal [15, 30], client.waits
    end

    test 'gives up when the server stays busy' do
      client = FakeClient.new(busy, busy, busy)

      error = assert_raises(Overpass::Client::BusyError) { client.query('q') }
      assert_equal 'Overpass returned HTTP 502: at capacity', error.message
      assert_equal 3, client.requests
    end

    test 'does not retry other HTTP errors' do
      client = FakeClient.new(Response.new('400', 'parse error near São'.b))

      error = assert_raises(Overpass::Client::Error) { client.query('q') }
      assert_equal 'Overpass returned HTTP 400: parse error near São', error.message
      assert_equal 1, client.requests
    end

    test 'raises on partial results reported with a 200' do
      client = FakeClient.new(ok('{"elements":[],"remark":"runtime error: Query timed out"}'))

      error = assert_raises(Overpass::Client::Error) { client.query('q') }
      assert_match 'Query timed out', error.message
    end

    test 'raises when the body is not JSON' do
      client = FakeClient.new(ok('<html></html>'))

      assert_raises(Overpass::Client::Error) { client.query('q') }
    end

    test 'wraps network failures' do
      client = FakeClient.new(Net::ReadTimeout.new)

      error = assert_raises(Overpass::Client::Error) { client.query('q') }
      assert_match 'Net::ReadTimeout', error.message
    end
  end
end
