# frozen_string_literal: true

require_relative 'boot'

require 'rails'
# What `rails/all` would load, minus Active Storage, Action Text, Action Mailbox and
# Action Mailer: nothing here uses them (no attachments, rich text or mail, and no
# tables for them). Action Mailbox needs Active Storage, so it goes with it. The
# Gemfile lists the matching gems one by one, so the unused ones are not installed.
%w[
  active_record/railtie
  action_controller/railtie
  action_view/railtie
  active_job/railtie
  action_cable/engine
  rails/test_unit/railtie
].each { |railtie| require railtie }

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module RoadTrip
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1
    config.i18n.available_locales = %i[en pt es]
    config.i18n.default_locale = :en

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
  end
end
