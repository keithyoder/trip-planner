# frozen_string_literal: true

namespace :exchange_rates do
  desc 'Fetch current rates from Open Exchange Rates into the cache file (uses one API call)'
  task refresh: :environment do
    response = Money.default_bank.refresh_rates
    # The gem keeps the old cache and says nothing when the API refuses a request.
    data = JSON.parse(response)
    abort "Open Exchange Rates refused the request: #{response}" unless data.key?('rates')

    puts "Exchange rates saved, dated #{Time.at(data.fetch('timestamp')).utc}. Restart the app to load them."
  end
end
