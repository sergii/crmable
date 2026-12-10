class HealthController < ApplicationController
  skip_before_action :require_authentication

  def show
    ActiveRecord::Base.with_connection { |connection| connection.select_value("SELECT 1") }
    render json: { status: "ok" }
  rescue ActiveRecord::ActiveRecordError, PG::Error
    render json: { status: "unavailable" }, status: :service_unavailable
  end
end
