# frozen_string_literal: true

require 'money/bank/open_exchange_rates_bank'

oxr = Money::Bank::OpenExchangeRatesBank.new
oxr.app_id = ENV['OPEN_EXCHANGE_RATES_APP_ID']
# Every API call counts against a monthly quota, so rates are read from this file
# and the API is only called when it doesn't exist yet. Refresh it with
# `bin/rails exchange_rates:refresh`.
oxr.cache = Rails.root.join('storage/exchange_rates.json').to_s
# Tests don't convert currencies, and CI has no app id. A test that needs
# exchange rates should set explicit ones on Money.default_bank.
oxr.update_rates unless Rails.env.test?

Money.default_bank = oxr

Money.default_currency = :brl

Money.locale_backend = :currency
Money.rounding_mode = BigDecimal::ROUND_HALF_UP
