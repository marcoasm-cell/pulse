# A conversation with the agent about a project, outside of runs: the agent
# reads the project's clone (read-only) and answers; nothing is committed. Only
# the user who started it sees it. See ChatResponder.
class Chat < ApplicationRecord
  MAX_TITLE_LENGTH = 120

  belongs_to :user
  belongs_to :project
  has_many :messages, -> { order(:id) }, class_name: "ChatMessage", dependent: :delete_all

  normalizes :title, with: ->(t) { t.to_s.strip }

  validates :title, presence: true, length: { maximum: MAX_TITLE_LENGTH }
  validates :provider, inclusion: { in: UserSettings::PROVIDERS }

  # Its own chats, in the projects the user can still see.
  def self.visible_to(user)
    where(user_id: user.id, project_id: Project.visible_to(user).select(:id))
  end

  # A title from the first line of the first message.
  def self.title_for(text)
    line = text.lines.map(&:strip).find(&:present?) || "Chat"
    line.length > MAX_TITLE_LENGTH ? "#{line[0, MAX_TITLE_LENGTH - 3]}..." : line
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
      id:, user_id:, project_id:, title:, provider:, model:, session_id:,
      replying: messages.loaded? ? messages.any?(&:pending?) : messages.pending.exists?,
      created_at:, updated_at:
    }
    json[:messages] = messages.map(&:as_json) if options&.dig(:messages)
    json
  end
end
