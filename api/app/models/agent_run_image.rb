# An image attached to an agent run's prompt, `position` in the order it was
# attached. The agent gets it as a file (see AgentRunner).
class AgentRunImage < ApplicationRecord
  # File extension by content type, for the file the agent reads.
  TYPES = { "image/png" => "png", "image/jpeg" => "jpg", "image/gif" => "gif", "image/webp" => "webp" }.freeze
  MAX_COUNT = 10
  MAX_BYTES = 10 * 1024 * 1024

  belongs_to :agent_run

  def filename = "image-#{position + 1}.#{TYPES.fetch(content_type)}"
end
