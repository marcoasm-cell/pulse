# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_31_000001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "agent_run_images", force: :cascade do |t|
    t.bigint "agent_run_id", null: false
    t.integer "position", null: false
    t.text "content_type", null: false
    t.binary "data", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false

    t.check_constraint "\"position\" >= 0", name: "agent_run_images_position_check"
    t.check_constraint "content_type = ANY (ARRAY['image/png'::text, 'image/jpeg'::text, 'image/gif'::text, 'image/webp'::text])", name: "agent_run_images_content_type_check"
    t.unique_constraint ["agent_run_id", "position"], name: "agent_run_images_agent_run_id_position_key"
  end

  create_table "agent_runs", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "project_id", null: false
    t.bigint "parent_run_id"
    t.text "status", default: "queued", null: false
    t.text "prompt", null: false
    t.text "result"
    t.text "error"
    t.integer "process_id"
    t.text "provider"
    t.text "model"
    t.text "commit_sha"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "started_at"
    t.timestamptz "finished_at"
    t.bigint "task_id"
    t.text "session_id"
    t.text "kind", default: "agent", null: false
    t.text "command_name"
    t.text "source_branch"
    t.text "target_branch"
    t.integer "image_count", default: 0, null: false
    t.text "held_reasons", default: [], null: false, array: true
    t.jsonb "steps", default: [], null: false
    t.boolean "private_session", default: false, null: false
    t.index ["project_id", "created_at"], name: "agent_runs_queue_idx", where: "(status = 'queued'::text)"
    t.index ["project_id"], name: "agent_runs_one_running_per_project", unique: true, where: "(status = 'running'::text)"
    t.index ["task_id"], name: "agent_runs_task_idx", where: "(task_id IS NOT NULL)"
    t.index ["user_id", "created_at"], name: "agent_runs_user_idx", order: { created_at: :desc }
    t.check_constraint "(kind = 'agent'::text) = (provider IS NOT NULL) AND (kind = 'command'::text) = (command_name IS NOT NULL)", name: "agent_runs_kind_fields_check"
    t.check_constraint "(kind = 'promote'::text) = (source_branch IS NOT NULL) AND (kind = 'promote'::text) = (target_branch IS NOT NULL)", name: "agent_runs_promote_fields_check"
    t.check_constraint "kind = ANY (ARRAY['agent'::text, 'command'::text, 'terminal'::text, 'promote'::text, 'prepare'::text])", name: "agent_runs_kind_check"
    t.check_constraint "provider = ANY (ARRAY['claude_code'::text, 'gemini'::text])", name: "agent_runs_provider_check"
    t.check_constraint "status = ANY (ARRAY['queued'::text, 'running'::text, 'completed'::text, 'held'::text, 'failed'::text, 'cancelled'::text, 'reviewed'::text, 'rejected'::text])", name: "agent_runs_status_check"
  end

  create_table "chat_message_images", force: :cascade do |t|
    t.bigint "chat_message_id", null: false
    t.integer "position", null: false
    t.text "content_type", null: false
    t.binary "data", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false

    t.check_constraint "\"position\" >= 0", name: "chat_message_images_position_check"
    t.check_constraint "content_type = ANY (ARRAY['image/png'::text, 'image/jpeg'::text, 'image/gif'::text, 'image/webp'::text])", name: "chat_message_images_content_type_check"
    t.unique_constraint ["chat_message_id", "position"], name: "chat_message_images_chat_message_id_position_key"
  end

  create_table "chat_messages", force: :cascade do |t|
    t.bigint "chat_id", null: false
    t.text "role", null: false
    t.text "content", default: "", null: false
    t.text "status", default: "completed", null: false
    t.text "error"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "finished_at"
    t.bigint "agent_run_id"
    t.integer "image_count", default: 0, null: false
    t.index ["agent_run_id"], name: "chat_messages_agent_run_key", unique: true, where: "(agent_run_id IS NOT NULL)"
    t.index ["chat_id", "id"], name: "chat_messages_chat_idx"
    t.index ["chat_id"], name: "chat_messages_one_pending", unique: true, where: "(status = 'pending'::text)"
    t.check_constraint "role = ANY (ARRAY['user'::text, 'assistant'::text])", name: "chat_messages_role_check"
    t.check_constraint "status = ANY (ARRAY['pending'::text, 'completed'::text, 'failed'::text, 'cancelled'::text])", name: "chat_messages_status_check"
  end

  create_table "chats", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "project_id"
    t.text "title", null: false
    t.text "provider", null: false
    t.text "model"
    t.text "session_id"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.bigint "organization_id", null: false
    t.index ["organization_id", "user_id"], name: "chats_organization_idx"
    t.index ["project_id"], name: "chats_project_idx"
    t.index ["user_id", "updated_at"], name: "chats_user_idx", order: { updated_at: :desc }
    t.check_constraint "length(btrim(title)) > 0", name: "chats_title_check"
    t.check_constraint "provider = ANY (ARRAY['claude_code'::text, 'gemini'::text])", name: "chats_provider_check"
  end

  create_table "git_hosts", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.text "source", null: false
    t.text "base_url"
    t.binary "token_encrypted", null: false
    t.text "account"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.text "host", null: false
    t.text "name", null: false
    t.text "author_name"
    t.text "author_email"
    t.bigint "organization_id", null: false
    t.index "organization_id, user_id, lower(name)", name: "git_hosts_org_user_name_key", unique: true
    t.index ["organization_id", "user_id", "host"], name: "git_hosts_org_user_host_idx"
    t.check_constraint "source = ANY (ARRAY['github'::text, 'gitlab'::text, 'gitea'::text])", name: "git_hosts_source_check"
  end

  create_table "integrations", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.text "source", null: false
    t.text "base_url"
    t.text "username"
    t.binary "token_encrypted", null: false
    t.text "account"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.bigint "organization_id", null: false

    t.check_constraint "source = ANY (ARRAY['jira'::text, 'trello'::text, 'openproject'::text, 'github'::text, 'gitlab'::text, 'linear'::text])", name: "integrations_source_check"
    t.unique_constraint ["organization_id", "user_id", "source"], name: "integrations_org_user_source_key"
  end

  create_table "live_apps", force: :cascade do |t|
    t.bigint "project_id", null: false
    t.bigint "user_id"
    t.text "slug", null: false
    t.text "status", default: "stopped", null: false
    t.integer "port"
    t.text "commit_sha"
    t.text "error"
    t.text "log"
    t.timestamptz "started_at"
    t.timestamptz "stopped_at"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false

    t.check_constraint "slug ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'::text", name: "live_apps_slug_check"
    t.check_constraint "status = ANY (ARRAY['starting'::text, 'running'::text, 'stopped'::text, 'failed'::text])", name: "live_apps_status_check"
    t.unique_constraint ["project_id"], name: "live_apps_project_id_key"
    t.unique_constraint ["slug"], name: "live_apps_slug_key"
  end

  create_table "organization_logos", primary_key: "organization_id", id: :bigint, default: nil, force: :cascade do |t|
    t.text "content_type", null: false
    t.binary "data", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.check_constraint "content_type = ANY (ARRAY['image/png'::text, 'image/jpeg'::text, 'image/gif'::text, 'image/webp'::text])", name: "organization_logos_content_type_check"
  end

  create_table "organization_members", primary_key: ["organization_id", "user_id"], force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "user_id", null: false
    t.text "role", default: "member", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.index ["user_id"], name: "organization_members_user_idx"
    t.check_constraint "role = ANY (ARRAY['admin'::text, 'member'::text])", name: "organization_members_role_check"
  end

  create_table "organizations", force: :cascade do |t|
    t.text "name", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.timestamptz "logo_updated_at"
    t.check_constraint "length(btrim(name)) > 0", name: "organizations_name_check"
  end

  create_table "project_members", primary_key: ["project_id", "user_id"], force: :cascade do |t|
    t.bigint "project_id", null: false
    t.bigint "user_id", null: false
    t.text "permission", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.index ["user_id"], name: "project_members_user_idx"
    t.check_constraint "permission = ANY (ARRAY['reader'::text, 'developer'::text, 'maintainer'::text])", name: "project_members_permission_check"
  end

  create_table "projects", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.text "name", null: false
    t.text "repo_url", null: false
    t.text "branch"
    t.text "status", default: "cloning", null: false
    t.text "error"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.text "repo_name", null: false
    t.text "task_tracker"
    t.text "task_tracker_id"
    t.bigint "git_host_id"
    t.jsonb "commands", default: [], null: false
    t.text "databases", default: [], null: false, array: true
    t.text "live_setup"
    t.text "live_start"
    t.bigint "organization_id", null: false
    t.text "verify_command"
    t.text "languages_command"
    t.text "dependencies_command"
    t.text "setup_fingerprint"
    t.boolean "live_public", default: false, null: false
    t.index ["git_host_id"], name: "projects_git_host_idx"
    t.index ["organization_id"], name: "projects_organization_idx"
    t.index ["repo_name"], name: "projects_repo_name_idx", unique: true
    t.index ["user_id"], name: "projects_user_idx"
    t.check_constraint "(task_tracker IS NULL) = (task_tracker_id IS NULL)", name: "projects_task_tracker_link_check"
    t.check_constraint "databases <@ ARRAY['postgres'::text, 'mysql'::text]", name: "projects_databases_check"
    t.check_constraint "status = ANY (ARRAY['cloning'::text, 'ready'::text, 'failed'::text])", name: "projects_status_check"
    t.check_constraint "task_tracker = ANY (ARRAY['jira'::text, 'trello'::text, 'openproject'::text, 'github'::text, 'gitlab'::text, 'linear'::text])", name: "projects_task_tracker_check"
  end

  create_table "tasks", force: :cascade do |t|
    t.bigint "project_id", null: false
    t.text "title", null: false
    t.text "description", default: "", null: false
    t.text "status", default: "todo", null: false
    t.bigint "assignee_id"
    t.bigint "creator_id"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.index ["assignee_id"], name: "tasks_assignee_idx", where: "(status <> 'done'::text)"
    t.index ["project_id", "status"], name: "tasks_project_idx"
    t.check_constraint "length(btrim(title)) > 0", name: "tasks_title_check"
    t.check_constraint "status = ANY (ARRAY['todo'::text, 'in_progress'::text, 'in_review'::text, 'done'::text])", name: "tasks_status_check"
  end

  create_table "user_settings", primary_key: "user_id", id: :bigint, default: nil, force: :cascade do |t|
    t.text "provider", default: "claude_code", null: false
    t.text "model"
    t.binary "token_encrypted"
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.jsonb "models", default: {}, null: false
    t.check_constraint "provider = ANY (ARRAY['claude_code'::text, 'gemini'::text])", name: "user_settings_provider_check"
  end

  create_table "users", force: :cascade do |t|
    t.text "email", null: false
    t.text "name", null: false
    t.text "password_hash", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.boolean "superadmin", default: false, null: false

    t.unique_constraint ["email"], name: "users_email_key"
  end

  add_foreign_key "agent_run_images", "agent_runs", name: "agent_run_images_agent_run_id_fkey", on_delete: :cascade
  add_foreign_key "agent_runs", "agent_runs", column: "parent_run_id", name: "agent_runs_parent_run_id_fkey", on_delete: :nullify
  add_foreign_key "agent_runs", "projects", name: "agent_runs_project_id_fkey", on_delete: :cascade
  add_foreign_key "agent_runs", "tasks", name: "agent_runs_task_id_fkey", on_delete: :nullify
  add_foreign_key "agent_runs", "users", name: "agent_runs_user_id_fkey", on_delete: :cascade
  add_foreign_key "chat_message_images", "chat_messages", name: "chat_message_images_chat_message_id_fkey", on_delete: :cascade
  add_foreign_key "chat_messages", "agent_runs", name: "chat_messages_agent_run_id_fkey", on_delete: :nullify
  add_foreign_key "chat_messages", "chats", name: "chat_messages_chat_id_fkey", on_delete: :cascade
  add_foreign_key "chats", "organizations", name: "chats_organization_id_fkey", on_delete: :cascade
  add_foreign_key "chats", "projects", name: "chats_project_id_fkey", on_delete: :cascade
  add_foreign_key "chats", "users", name: "chats_user_id_fkey", on_delete: :cascade
  add_foreign_key "git_hosts", "organizations", name: "git_hosts_organization_id_fkey", on_delete: :cascade
  add_foreign_key "git_hosts", "users", name: "git_hosts_user_id_fkey", on_delete: :cascade
  add_foreign_key "integrations", "organizations", name: "integrations_organization_id_fkey", on_delete: :cascade
  add_foreign_key "integrations", "users", name: "integrations_user_id_fkey", on_delete: :cascade
  add_foreign_key "live_apps", "projects", name: "live_apps_project_id_fkey", on_delete: :cascade
  add_foreign_key "live_apps", "users", name: "live_apps_user_id_fkey", on_delete: :nullify
  add_foreign_key "organization_logos", "organizations", name: "organization_logos_organization_id_fkey", on_delete: :cascade
  add_foreign_key "organization_members", "organizations", name: "organization_members_organization_id_fkey", on_delete: :cascade
  add_foreign_key "organization_members", "users", name: "organization_members_user_id_fkey", on_delete: :cascade
  add_foreign_key "project_members", "projects", name: "project_members_project_id_fkey", on_delete: :cascade
  add_foreign_key "project_members", "users", name: "project_members_user_id_fkey", on_delete: :cascade
  add_foreign_key "projects", "git_hosts", name: "projects_git_host_id_fkey", on_delete: :nullify
  add_foreign_key "projects", "organizations", name: "projects_organization_id_fkey", on_delete: :cascade
  add_foreign_key "projects", "users", name: "projects_user_id_fkey", on_delete: :cascade
  add_foreign_key "tasks", "projects", name: "tasks_project_id_fkey", on_delete: :cascade
  add_foreign_key "tasks", "users", column: "assignee_id", name: "tasks_assignee_id_fkey", on_delete: :nullify
  add_foreign_key "tasks", "users", column: "creator_id", name: "tasks_creator_id_fkey", on_delete: :nullify
  add_foreign_key "user_settings", "users", name: "user_settings_user_id_fkey", on_delete: :cascade
end
