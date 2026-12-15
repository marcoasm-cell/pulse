# A conversation with the agent, outside of runs: about a project (the agent
# reads its clone, read-only, and answers; nothing is committed) or a general
# one, about no project (see #general?). Only the user who started it sees it.
# See ChatResponder.
class Chat < ApplicationRecord
  MAX_TITLE_LENGTH = 120

  # Where a general chat's agent works: an empty folder of the user's, read-only
  # (Sandbox only needs an `id` for its home and a `dir`).
  Workspace = Data.define(:id, :dir)

  belongs_to :organization
  belongs_to :user
  belongs_to :project, optional: true
  has_many :messages, -> { order(:id) }, class_name: "ChatMessage", dependent: :delete_all

  normalizes :title, with: ->(t) { t.to_s.strip }

  validates :title, presence: true, length: { maximum: MAX_TITLE_LENGTH }
  validates :provider, inclusion: { in: UserSettings::PROVIDERS }
  validate :project_in_organization, if: :project

  # Without one, the project's, or for a general chat the user's first.
  before_validation(on: :create) { self.organization ||= project&.organization || user&.default_organization }

  # Its own chats in the organization: the general ones and those in the
  # projects the user can still see.
  def self.visible_to(user, organization)
    return none unless organization

    mine = where(user_id: user.id, organization_id: organization.id)
    mine.where(project_id: nil).or(mine.where(project_id: Project.visible_to(user, organization).select(:id)))
  end

  # A title from the first line of the first message.
  def self.title_for(text)
    line = text.lines.map(&:strip).find(&:present?) || "Chat"
    line.length > MAX_TITLE_LENGTH ? "#{line[0, MAX_TITLE_LENGTH - 3]}..." : line
  end

  # Not about any project.
  def general? = project_id.nil?

  # What the agent works in: the project, or for a general chat the user's
  # workspace (created when missing). Shared by the user's general chats, so
  # their Claude Code sessions are kept in the same sandbox home.
  def workspace
    return project unless general?

    space = Workspace.new(id: "chats-user-#{user_id}", dir: Sandbox.settings.homes_dir.join("chats-user-#{user_id}-workspace"))
    FileUtils.mkdir_p(space.dir, mode: 0o700)
    space
  end

  # The reply being written, if any.
  def pending_reply
    messages.pending.last
  end

  # Adds the user's message and a pending reply, and starts writing it.
  # Raises ActiveRecord::RecordNotUnique when a reply is already pending.
  def ask!(text)
    reply = transaction do
      messages.create!(role: "user", content: text)
      touch
      messages.create!(role: "assistant", status: "pending")
    end
    ChatResponder.start(reply)
    reply
  end

  # With `messages: true`, its messages too.
  def as_json(options = nil)
    json = {
      id:, organization_id:, user_id:, project_id:, title:, provider:, model:, session_id:,
      replying: messages.loaded? ? messages.any?(&:pending?) : messages.pending.exists?,
      created_at:, updated_at:
    }
    json[:messages] = messages.map(&:as_json) if options&.dig(:messages)
    json
  end

  private
    def project_in_organization
      errors.add(:project, "is in another organization") if project.organization_id != organization_id
    end
end
