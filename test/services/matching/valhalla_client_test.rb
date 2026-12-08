# frozen_string_literal: true

require 'test_helper'

class MatchingValhallaClientTest < ActiveSupport::TestCase
  include PolylineEncoding

  POINTS = [[-8.0, -34.9], [-8.001, -34.9]].freeze

  def client(status: 200, body: nil, requests: [])
    body ||= { trip: { legs: [{ shape: encode_polyline(POINTS) }] } }.to_json
    transport = lambda { |uri, json|
      requests << [uri, JSON.parse(json)]
      [status, body]
    }
    Matching::ValhallaClient.new(base_url: 'https://valhalla.test/', request_interval: 0, transport: transport)
  end

  test 'sends the points and costing to trace_route and returns the matched route' do
    requests = []

    route = client(requests: requests).trace_route(POINTS, costing: 'pedestrian')

    uri, body = requests.sole
    assert_equal 'https://valhalla.test/trace_route', uri.to_s
    assert_equal({ 'lat' => -8.0, 'lon' => -34.9 }, body['shape'].first)
    assert_equal 'pedestrian', body['costing']
    assert_equal POINTS, route
  end

  test 'the legs of an answer are joined into one route' do
    legs = [{ shape: encode_polyline(POINTS) }, { shape: encode_polyline([[-8.002, -34.9]]) }]
    body = { trip: { legs: legs } }.to_json

    route = client(body: body).trace_route(POINTS, costing: 'auto')

    assert_equal [*POINTS, [-8.002, -34.9]], route
  end

  test 'an HTTP error is raised with the status and what the server said' do
    slow = client(status: 429, body: 'slow down')
    error = assert_raises(Matching::Error) { slow.trace_route(POINTS, costing: 'auto') }

    assert_match(/HTTP 429.*slow down/, error.message)
  end

  test 'an answer with no route is raised, not treated as an empty match' do
    assert_raises(Matching::Error) { client(body: { trip: { legs: [] } }.to_json).trace_route(POINTS, costing: 'auto') }
  end

  test 'requests are spaced by the interval' do
    slept = []
    answer = [200, { trip: { legs: [{ shape: encode_polyline(POINTS) }] } }.to_json]
    matcher = Matching::ValhallaClient.new(base_url: 'https://v.test', request_interval: 5, transport: ->(*) { answer })
    matcher.define_singleton_method(:sleep) { |seconds| slept << seconds }

    2.times { matcher.trace_route(POINTS, costing: 'auto') }

    assert_equal 1, slept.size
    assert_in_delta 5, slept.first, 0.5
  end
end
