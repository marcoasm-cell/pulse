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

ActiveRecord::Schema[8.1].define(version: 2026_10_31_000004) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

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
    t.index ["repo_name"], name: "projects_repo_name_idx", unique: true
    t.index ["user_id"], name: "projects_user_idx"
    t.check_constraint "status = ANY (ARRAY['cloning'::text, 'ready'::text, 'failed'::text])", name: "projects_status_check"
  end

  create_table "tasks", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "project_id", null: false
    t.bigint "parent_task_id"
    t.text "status", default: "queued", null: false
    t.text "prompt", null: false
    t.text "result"
    t.text "error"
    t.integer "process_id"
    t.text "provider", null: false
    t.text "model"
    t.text "commit_sha"
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "started_at"
    t.timestamptz "finished_at"
    t.index ["project_id", "created_at"], name: "tasks_queue_idx", where: "(status = 'queued'::text)"
    t.index ["project_id"], name: "tasks_one_running_per_project", unique: true, where: "(status = 'running'::text)"
    t.index ["user_id", "created_at"], name: "tasks_user_idx", order: { created_at: :desc }
    t.check_constraint "provider = ANY (ARRAY['claude_code'::text, 'gemini'::text])", name: "tasks_provider_check"
    t.check_constraint "status = ANY (ARRAY['queued'::text, 'running'::text, 'completed'::text, 'failed'::text, 'cancelled'::text, 'reviewed'::text, 'rejected'::text])", name: "tasks_status_check"
  end

  create_table "user_settings", primary_key: "user_id", id: :bigint, default: nil, force: :cascade do |t|
    t.text "provider", default: "claude_code", null: false
    t.text "model"
    t.binary "token_encrypted"
    t.text "git_username"
    t.binary "git_token_encrypted"
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.check_constraint "provider = ANY (ARRAY['claude_code'::text, 'gemini'::text])", name: "user_settings_provider_check"
  end

  create_table "users", force: :cascade do |t|
    t.text "email", null: false
    t.text "name", null: false
    t.text "password_hash", null: false
    t.timestamptz "created_at", default: -> { "now()" }, null: false
    t.timestamptz "updated_at", default: -> { "now()" }, null: false
    t.boolean "admin", default: false, null: false

    t.unique_constraint ["email"], name: "users_email_key"
  end

  add_foreign_key "project_members", "projects", name: "project_members_project_id_fkey", on_delete: :cascade
  add_foreign_key "project_members", "users", name: "project_members_user_id_fkey", on_delete: :cascade
  add_foreign_key "projects", "users", name: "projects_user_id_fkey", on_delete: :cascade
  add_foreign_key "tasks", "projects", name: "tasks_project_id_fkey", on_delete: :cascade
  add_foreign_key "tasks", "tasks", column: "parent_task_id", name: "tasks_parent_task_id_fkey", on_delete: :nullify
  add_foreign_key "tasks", "users", name: "tasks_user_id_fkey", on_delete: :cascade
  add_foreign_key "user_settings", "users", name: "user_settings_user_id_fkey", on_delete: :cascade
end
