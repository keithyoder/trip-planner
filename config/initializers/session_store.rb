# frozen_string_literal: true

# Without expire_after the login cookie dies when the browser closes. The 30 days
# count from the last visit, so someone following the trip stays signed in.
# The key is Rails' default for this app: changing it would sign everyone out.
# Removing a User still ends their access at once, since it is loaded on every request.
Rails.application.config.session_store :cookie_store, key: '_road_trip_session', expire_after: 30.days
