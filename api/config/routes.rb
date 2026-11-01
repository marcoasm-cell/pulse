Rails.application.routes.draw do
  get "healthz" => "health#show"

  namespace :api, defaults: { format: :json } do
    post "auth/register" => "auth#register"
    post "auth/login" => "auth#login"

    resource :me, only: %i[show update], controller: "me" do
      get "settings" => "me#settings"
      put "settings" => "me#update_settings"
    end

    resources :users, only: %i[index show create update]

    resources :projects, only: %i[index show create update destroy] do
      post "clone", on: :member, action: :reclone
      resources :members, only: %i[index update destroy], controller: "project_members"
    end

    resources :tasks, only: %i[index show create update destroy] do
      post "cancel", on: :member
      post "review", on: :member
    end

    match "*path", to: "base#not_found", via: :all, format: false
  end

  # Everything else is the web app (Pulse::WebApp); other methods are 404s.
  match "*path", to: "application#not_found", via: :all, format: false
end
