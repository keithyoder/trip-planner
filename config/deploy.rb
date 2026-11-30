# frozen_string_literal: true

# config valid for current version and patch releases of Capistrano
lock '~> 3.20.0'

set :application, 'trip-planner'
set :repo_url, 'https://github.com/keithyoder/trip-planner.git'

# One source for the Ruby version; the deploy stops early if the server lacks it.
set :rbenv_ruby, File.read(File.expand_path('../.ruby-version', __dir__)).strip

# Default branch is :master
set :branch, ENV['BRANCH'] || 'main'

# Default deploy_to directory is /var/www/my_app_name
# set :deploy_to, "/var/www/my_app_name"

# Default value for :format is :airbrussh.
# set :format, :airbrussh

# You can configure the Airbrussh format using :format_options.
# These are the defaults.
# set :format_options, command_output: true, log_file: "log/capistrano.log", color: :auto, truncate: :auto

# Default value for :pty is false
# set :pty, true

# Default value for :linked_files is []
# append :linked_files, "config/database.yml", 'config/master.key'
append :linked_files, 'config/master.key'
append :linked_files, '.env.production'
# Holds the exchange rate cache, which has to survive deploys.
append :linked_dirs, 'storage'

# Default value for linked_dirs is []
# append :linked_dirs, "log", "tmp/pids", "tmp/cache", "tmp/sockets", "public/system", "vendor", "storage"

# Default value for default_env is {}
# set :default_env, { path: "/opt/ruby/bin:$PATH" }

# Default value for local_user is ENV['USER']
# set :local_user, -> { `git config user.name`.chomp }

# Default value for keep_releases is 5
# set :keep_releases, 5

# Uncomment the following to require manually verifying the host key before first deploy.
# set :ssh_options, verify_host_key: :secure

namespace :deploy do
  desc 'Restart telemetry-sync service'
  task :restart_telemetry_sync do
    on roles(:app) do
      # -n fails at once instead of waiting at a password prompt. The server needs
      # a sudoers rule allowing exactly this command.
      execute :sudo, '-n', :systemctl, :restart, 'telemetry-sync.service'
    end
  end
end

# Last, so a failed restart doesn't also skip the cleanup of old releases.
after 'deploy:finished', 'deploy:restart_telemetry_sync'
