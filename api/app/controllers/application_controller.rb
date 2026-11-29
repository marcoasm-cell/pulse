class ApplicationController < ActionController::API
  # Rendered as `{"error": message}` with the given status.
  class HttpError < StandardError
    attr_reader :status

    def initialize(status, message)
      super(message)
      @status = status
    end
  end

  rescue_from StandardError do |e|
    Rails.logger.error("internal error: #{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}")
    render_error :internal_server_error, "internal error"
  end
  rescue_from ActiveRecord::RecordNotFound do
    render_error :not_found, "not found"
  end
  rescue_from ActionController::ParameterMissing do |e|
    render_error :bad_request, "#{e.param} is required"
  end
  rescue_from ActionDispatch::Http::Parameters::ParseError do
    render_error :bad_request, "invalid JSON body"
  end
  rescue_from HttpError do |e|
    render_error e.status, e.message
  end

  def not_found
    render_error :not_found, "not found"
  end

  private
    def render_error(status, message)
      render json: { error: message }, status:
    end

    def bad_request!(message) = raise(HttpError.new(:bad_request, message))
    def conflict!(message) = raise(HttpError.new(:conflict, message))
    def unauthorized! = raise(HttpError.new(:unauthorized, "unauthorized"))
    def forbidden!(message) = raise(HttpError.new(:forbidden, message))
    def not_found!(message) = raise(HttpError.new(:not_found, message))

    def boolean(value)
      ActiveModel::Type::Boolean.new.cast(value) || false
    end

    # A trimmed string param; nil when absent.
    def string_param(key)
      value = params[key]
      value.to_s.strip unless value.nil?
    end
end
