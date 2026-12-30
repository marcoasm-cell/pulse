# An image attached to a chat message, `position` in the order it was
# attached. The agent gets it as a file (see ChatResponder); types and limits
# are the runs' (AgentRunImage).
class ChatMessageImage < ApplicationRecord
  belongs_to :chat_message

  def filename = "image-#{position + 1}.#{AgentRunImage::TYPES.fetch(content_type)}"
end
