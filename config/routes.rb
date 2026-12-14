# frozen_string_literal: true

Rails.application.routes.draw do # rubocop:disable Metrics/BlockLength
  devise_for :users, controllers: { omniauth_callbacks: 'users/omniauth_callbacks' }
  devise_scope :user do
    # Devise's failure app redirects to new_user_session, so this name is required.
    get '/login', to: 'sessions#new', as: :new_user_session
    delete '/logout', to: 'sessions#destroy', as: :destroy_user_session
  end

  root 'welcome#index'
  post '/locale/:locale', to: 'locales#update', as: :locale
  get 'routes/new'
  get 'dashboard', to: 'dashboard#index'
  get 'dashboard/fuel', to: 'dashboard#fuel', as: :dashboard_fuel
  # The read-only side: what viewers (non-admins) see after signing in.
  get 'follow', to: 'follow#index'
  get 'follow/routes/:id', to: 'follow/routes#show', as: :follow_route
  get 'follow/now_playing', to: 'follow/now_playing#show', as: :follow_now_playing
  get 'follow/songs', to: 'follow/songs#show', as: :follow_songs
  post 'follow/queue', to: 'follow/songs#create', as: :follow_queue

  # The one Spotify sign-in behind "now playing" (admin only).
  resource :spotify_connection, path: 'spotify', only: %i[show create destroy]
  get 'spotify/callback', to: 'spotify_connections#callback', as: :spotify_callback

  namespace :fuel do
    resources :fill_ups, except: :show
  end

  resources :trip_logs, only: %i[index show update] do
    collection do
      get :today
    end
    member do
      get :point
    end
  end

  resources :stops, only: %i[edit update] do
    resources :expenses, only: [:create] do
      collection do
        post :from_receipt
      end
    end
  end

  resources :trips do
    resources :waypoints
    resources :routes do
      collection do
        get :on_date
      end
      member do
        get :network_coverage
        get :day_plan_pdf
        post :calculate
        post :generate_day_plan
      end
      resources :overpass, param: :type, only: %i[index show] do
        collection do
          post :create
        end
        member do
          post :import_waypoint
        end
      end
    end
    resource :budget, only: :show
    member do
      get :currencies
    end
  end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Defines the root path route ("/")
  # root "articles#index"
end
