# frozen_string_literal: true

require 'test_helper'

class TranslateRouteJobTest < ActiveSupport::TestCase
  include LandingTripHelpers

  test 'clears translations only on waypoints with no English notes' do
    trip = trips(:one)
    Route.where(trip: trip).delete_all
    Waypoint.where(trip: trip).delete_all
    add_route(trip, from_seq: 1, to_seq: 2, lat_from: -23.0, lat_to: -24.0)
    orphan, untouched = trip.waypoints.order(:sequence).to_a
    orphan.update!(notes: { 'es' => 'Huérfano.', 'pt' => 'Órfão.' })

    # No English anywhere on the route, so no API call is made.
    TranslateRouteJob.perform_now(Route.where(trip: trip).sole.id)

    assert_empty orphan.reload.notes
    assert_empty untouched.reload.notes
  end
end
