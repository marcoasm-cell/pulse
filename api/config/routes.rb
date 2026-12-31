Rails.application.routes.draw do
  get "healthz" => "health#show"

  namespace :api, defaults: { format: :json } do
    post "auth/register" => "auth#register"
    post "auth/login" => "auth#login"

    resource :me, only: %i[show update], controller: "me" do
      get "settings" => "me#settings"
      put "settings" => "me#update_settings"
      get "models" => "me#models"
      get "integrations" => "integrations#index"
      put "integrations/:source" => "integrations#update"
      get "integrations/:source/projects" => "integrations#projects"
      delete "integrations/:source" => "integrations#destroy"
      get "git_hosts" => "git_hosts#index"
      post "git_hosts" => "git_hosts#create"
      patch "git_hosts/:id" => "git_hosts#update"
      delete "git_hosts/:id" => "git_hosts#destroy"
    end

    resources :organizations, only: %i[index create update] do
      post "switch", on: :member
      get "logo", on: :member
      put "logo", on: :member, action: :update_logo
      delete "logo", on: :member, action: :destroy_logo
    end

    resources :users, only: %i[index show create update destroy]

    resources :projects, only: %i[index show create update destroy] do
      post "clone", on: :member, action: :reclone
      get "assignees", on: :member
      resources :members, only: %i[index update destroy], controller: "project_members"
      resources :tasks, only: %i[index create], controller: "project_tasks"
      get "tree" => "project_files#tree"
      get "file" => "project_files#show"
      post "commands/:name/run" => "project_commands#run", constraints: { name: %r{[^/]+} }, format: false
      post "terminal" => "project_terminals#create"
      post "promote" => "project_promotions#create"
      resource :preparation, only: %i[show create], controller: "project_preparations"
      resource :live, only: %i[show create destroy], controller: "project_live_apps" do
        post "open"
      end
    end

    resources :agent_runs, only: %i[index show create update destroy] do
      post "cancel", on: :member
      post "review", on: :member
      get "diff", on: :member
      get "images/:position" => "agent_runs#image", on: :member, constraints: { position: /\d+/ }
    end

    resources :tasks, only: %i[index show update destroy]

    resources :chats, only: %i[index show create update destroy] do
      post "messages", on: :member, action: :message
      get "messages/:message_id/images/:position" => "chats#image", on: :member,
        constraints: { message_id: /\d+/, position: /\d+/ }
      post "run", on: :member
      post "cancel", on: :member
    end

    # The web terminal's WebSocket; the ticket comes from POST /api/projects/:id/terminal.
    get "terminal/:ticket" => TerminalSocket.new, format: false

    match "*path", to: "base#not_found", via: :all, format: false
  end

  # Everything else is the web app (Pulse::WebApp); other methods are 404s.
  match "*path", to: "application#not_found", via: :all, format: false
end
