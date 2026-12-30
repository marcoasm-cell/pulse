# Chats with the agent about a project, outside of runs (see Chat). Each user
# only sees their own, in the projects they can still see.
class Api::ChatsController < Api::BaseController
  MAX_MESSAGE_LENGTH = 100_000

  # GET ?project_id=&limit= → the chats, most recently active first, without
  # messages. `project_id=general` for the general chats only.
  def index
    chats = current_chats.order(updated_at: :desc).limit((params[:limit] || 100).to_i.clamp(1, 500))
    if params[:project_id] == "general"
      chats = chats.where(project_id: nil)
    elsif params[:project_id].present?
      chats = chats.where(project_id: params[:project_id])
    end
    render json: chats
  end

  # The chat with its messages.
  def show
    render json: chat_json(current_chats.find(params[:id]))
  end

  # POST {project_id?, message, provider?, model?, images?}: starts a chat with
  # its first message; the reply is written in the background (pending until
  # then). Without a project_id, a general chat, about no project. The images
  # ([{content_type, data}], as for runs) are given to the agent as files.
  def create
    text = message_param
    images = image_params
    if params[:project_id].present?
      project = current_projects.find_by(id: params[:project_id]) or bad_request!("project not found")
      conflict!("project is #{project.status}; its repository isn't cloned") unless project.ready?
    end

    # Provider and model default to the user's settings (the model only for
    # their preferred provider), as for runs.
    settings = UserSettings.find(current_user_id)
    provider = params[:provider] || settings.provider
    bad_request!("provider must be one of: #{UserSettings::PROVIDERS.join(", ")}") unless UserSettings::PROVIDERS.include?(provider)
    model = string_param(:model).presence || (settings.model if provider == settings.provider)

    chat = Chat.create!(organization: current_organization, user_id: current_user_id, project:, title: Chat.title_for(text), provider:, model:)
    chat.ask!(text, images:)
    render json: chat_json(chat.reload), status: :created
  end

  # GET: an image attached to one of its messages, by position (from 0).
  def image
    message = current_chats.find(params[:id]).messages.find(params[:message_id])
    image = message.images.find_by(position: params[:position].to_i) or not_found!("image not found")
    send_data image.data, type: image.content_type, filename: image.filename, disposition: "inline"
  end

  # PATCH {title}
  def update
    chat = current_chats.find(params[:id])
    chat.title = string_param(:title) if params.key?(:title)
    bad_request!(chat.errors.full_messages.to_sentence) unless chat.valid?
    chat.save!
    render json: chat
  end

  # POST {message, images?}: the next message; 409 while the agent is still replying.
  def message
    text = message_param
    images = image_params
    chat = current_chats.find(params[:id])
    not_busy!(chat)
    if chat.project && !chat.project.ready?
      conflict!("project is #{chat.project.status}; its repository isn't cloned")
    end

    begin
      chat.ask!(text, images:)
    rescue Chat::Busy
      conflict!("the agent is still working; wait or stop it first")
    end
    render json: chat_json(chat.reload), status: :created
  end

  # POST {instructions?, project_id?, images?}: queues a run that carries out
  # what was discussed, continuing the conversation (see Chat#run!), with the
  # images attached to it. A general chat needs the project_id, and is about
  # that project from then on.
  def run
    chat = current_chats.find(params[:id])
    not_busy!(chat)
    images = image_params
    instructions = string_param(:instructions).to_s.strip
    bad_request!("instructions can be at most #{MAX_MESSAGE_LENGTH} characters") if instructions.length > MAX_MESSAGE_LENGTH
    project = chat.project
    if chat.general?
      project = current_projects.find_by(id: params.require(:project_id)) or bad_request!("project not found")
    elsif params[:project_id].present? && params[:project_id].to_i != project.id
      bad_request!("the chat is about another project")
    end
    conflict!("project is #{project.status}; its repository isn't cloned") unless project.ready?

    begin
      chat.run!(instructions, project:, images:)
    rescue Chat::Busy
      conflict!("the agent is still working; wait or stop it first")
    end
    render json: chat_json(chat.reload), status: :created
  end

  # Stops the reply being written.
  def cancel
    chat = current_chats.find(params[:id])
    reply = chat.pending_reply or conflict!("the agent isn't replying")
    # Not being written in this process (it restarted): just mark it.
    reply.finish!("cancelled") unless ChatResponder.cancel(reply)
    render json: chat_json(chat.reload), status: :accepted
  end

  def destroy
    chat = current_chats.find(params[:id])
    not_busy!(chat)
    chat.destroy!
    head :no_content
  end

  private
    def current_chats
      Chat.visible_to(current_user, current_organization)
    end

    def not_busy!(chat)
      conflict!("the agent is still replying; wait or stop it first") if chat.pending_reply
      if (run = chat.active_run)
        conflict!("run ##{run.id} is #{run.status}; wait for it or cancel it first")
      end
    end

    def chat_json(chat)
      chat.as_json(messages: true)
    end

    def message_param
      text = params.require(:message).to_s.strip
      bad_request!("message is required") if text.empty?
      bad_request!("message can be at most #{MAX_MESSAGE_LENGTH} characters") if text.length > MAX_MESSAGE_LENGTH
      text
    end
end
