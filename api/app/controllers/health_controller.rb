class HealthController < ApplicationController
  def show
    ActiveRecord::Base.connection.select_value("SELECT 1")
    render json: { service: "pulse", status: "ok", version: Pulse::VERSION }
  rescue ActiveRecord::ActiveRecordError, PG::Error
    render json: { service: "pulse", status: "db_unavailable", version: Pulse::VERSION }, status: :service_unavailable
  end
end
