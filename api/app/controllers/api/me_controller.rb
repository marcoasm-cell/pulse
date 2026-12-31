class Api::MeController < Api::BaseController
  # The user, with the organization they work in and those they can switch to.
  def show
    render json: me_json(current_user, current_organization_or_nil)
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
    render json: me_json(user, current_organization_or_nil)
  end

  def settings
    render json: current_user.settings
  end

  # GET ?provider= (default the user's): the models to suggest for it, listed
  # by its API with the user's token, or a fixed list. [{id, name}]
  def models
    s = current_user.settings
    provider = params[:provider].presence || s.provider
    bad_request!("provider must be one of: #{UserSettings::PROVIDERS.join(", ")}") unless UserSettings::PROVIDERS.include?(provider)
    render json: ProviderModels.list(provider, s.token)
  end

  # PUT {provider?, model?, token?, clear_token?}
  # An empty model clears it; the token is never sent back. The provider token
  # is the user's own, in every organization; git and tracker credentials are
  # per organization: see GitHostsController and IntegrationsController.
  def update_settings
    s = current_user.settings
    if (provider = params[:provider])
      bad_request!("provider must be one of: #{UserSettings::PROVIDERS.join(", ")}") unless UserSettings::PROVIDERS.include?(provider)
      s.provider = provider
    end
    s.model = string_param(:model).presence if params.key?(:model)

    if boolean(params[:clear_token])
      s.token = nil
    elsif (token = string_param(:token).presence)
      s.token = token
    end

    s.save!
    render json: s
  end
end
