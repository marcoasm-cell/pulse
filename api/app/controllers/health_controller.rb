class HealthController < ApplicationController
  def show
    ActiveRecord::Base.connection.select_value("SELECT 1")
    render json: { status: "ok", version: Pulse::VERSION }
  rescue ActiveRecord::ActiveRecordError, PG::Error
    render json: { status: "db_unavailable" }, status: :service_unavailable
  end
end
