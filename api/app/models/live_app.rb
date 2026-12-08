# A project's live app: its `dev` running on the server, behind
# <slug>.<[live] domain> (see LiveApps). The row stays once created, so the
# app keeps its URL; `status` says whether it's up.
class LiveApp < ApplicationRecord
  enum :status, %w[starting running stopped failed].index_by(&:itself)

  # Statuses with a process behind them.
  ACTIVE = %w[starting running].freeze
  MAX_SLUG = 50

  belongs_to :project
  # Who started it last.
  belongs_to :user, optional: true

  # The repository name as a DNS label (`My_App.web` → `my-app-web`), with the
  # project id added when another project has it already.
  def self.slug_for(project)
    base = project.repo_name.downcase.gsub(/[^a-z0-9]+/, "-").first(MAX_SLUG).gsub(/\A-+|-+\z/, "").presence || "app"
    where(slug: base).where.not(project_id: project.id).exists? ? "#{base}-#{project.id}" : base
  end

  def active? = ACTIVE.include?(status)

  def url = Pulse.settings.live.url(slug)

  def host = URI(url).host
end
