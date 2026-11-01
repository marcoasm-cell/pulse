class Api::MeController < Api::BaseController
  def show
    render json: current_user
  end

  # PATCH {name?, current_password?, new_password?}
  def update
    user = current_user
    if (new_password = params[:new_password])
      bad_request!("current_password is incorrect") unless user.password_matches?(params[:current_password])
      bad_request!("password must be at least #{User::MIN_PASSWORD_LENGTH} characters") if new_password.to_s.length < User::MIN_PASSWORD_LENGTH
      user.password = new_password.to_s
    end
    name = string_param(:name)
    user.name = name if name.present?
    user.save!
    render json: user
  end

  def settings
    render json: current_user.settings
  end

  # PUT {provider?, model?, token?, clear_token?, git_username?, git_token?, clear_git_token?}
  # An empty model or git_username clears it; tokens are never sent back.
  def update_settings
    s = current_user.settings
    if (provider = params[:provider])
      bad_request!("provider must be one of: #{UserSettings::PROVIDERS.join(", ")}") unless UserSettings::PROVIDERS.include?(provider)
      s.provider = provider
    end
    s.model = string_param(:model).presence if params.key?(:model)
    s.git_username = string_param(:git_username).presence if params.key?(:git_username)

    if boolean(params[:clear_token])
      s.token = nil
    elsif (token = string_param(:token).presence)
      s.token = token
    end
    if boolean(params[:clear_git_token])
      s.git_token = nil
    elsif (git_token = string_param(:git_token).presence)
      s.git_token = git_token
    end

    s.save!
    render json: s
  end
end
