# A conversation with the agent, outside of runs: about a project (the agent
# reads its clone, read-only, and answers; nothing is committed) or a general
# one, about no project (see #general?). Only the user who started it sees it.
# See ChatResponder. What was discussed is carried out by a run that continues
# the conversation (see #run!).
class Chat < ApplicationRecord
  MAX_TITLE_LENGTH = 120

  # The agent is replying, or a run started from the chat isn't over.
  class Busy < StandardError; end

  # A run's prompt when the user adds no instructions of their own.
  DEFAULT_RUN_PROMPT = "Implement what we discussed"

  # How many earlier messages are sent as text when the conversation can't be
  # resumed, how much of each one and of all of them (a program's argument can
  # have at most 128 KB).
  MAX_CONTEXT_MESSAGES = 20
  MAX_CONTEXT_MESSAGE_BYTES = 8 * 1024
  MAX_CONTEXT_BYTES = 64 * 1024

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

  # The run started from it that's queued or in progress, if any.
  def active_run
    messages.of_active_runs.last&.agent_run
  end

  # The last run started from it.
  def last_run
    messages.where.not(agent_run_id: nil).last&.agent_run
  end

  # The finished messages before `message`, oldest first.
  def history(message)
    messages.where(id: ...message.id).where(status: "completed")
      .where.not(content: "").reorder(id: :desc).limit(MAX_CONTEXT_MESSAGES).to_a.reverse
  end

  # `history` as text, for a conversation that can't be resumed: the latest that fit.
  def self.history_text(history)
    size = 0
    parts = history.reverse.map { |m| "## #{m.user? ? "Developer" : "You"}\n#{AgentRunner.tail(m.content, MAX_CONTEXT_MESSAGE_BYTES)}\n" }
      .take_while { |part| (size += part.bytesize) <= MAX_CONTEXT_BYTES }
    "The conversation so far, oldest first:\n\n#{parts.reverse.join("\n")}"
  end

  # Queues a run that carries out what was discussed, with `instructions` (if
  # any) as its prompt: it resumes this conversation, which waits for it and
  # goes on from there. A general chat becomes one about `project`. `images`
  # ([content_type, bytes] pairs) are attached to the run. Raises Busy.
  def run!(instructions, project: self.project, images: [])
    with_lock do
      raise Busy if pending_reply || active_run

      # The general chats' sessions are in another sandbox home.
      update!(project:, session_id: nil) if general?
      prompt = instructions.presence || DEFAULT_RUN_PROMPT
      # Its parent's changes are restored if they're still held.
      run = AgentRun.create!(user_id:, project:, parent_run: last_run, prompt:, provider:, model:, private_session: true,
        image_count: images.size)
      images.each_with_index { |(content_type, data), position| run.images.create!(position:, content_type:, data:) }
      messages.create!(role: "user", content: prompt)
      messages.create!(role: "assistant", agent_run: run)
      touch
      run
    end
  end

  # Adds the user's message, with `images` ([content_type, bytes] pairs), and a
  # pending reply, and starts writing it. Raises Busy.
  def ask!(text, images: [])
    reply = with_lock do
      raise Busy if pending_reply || active_run

      message = messages.create!(role: "user", content: text, image_count: images.size)
      images.each_with_index { |(content_type, data), position| message.images.create!(position:, content_type:, data:) }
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
      running: messages.of_active_runs.exists?, created_at:, updated_at:
    }
    json[:messages] = messages.includes(:agent_run).map(&:as_json) if options&.dig(:messages)
    json
  end

  private
    def project_in_organization
      errors.add(:project, "is in another organization") if project.organization_id != organization_id
    end
end
