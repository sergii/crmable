class ApplicationController < ActionController::Base
  before_action :require_authentication

  private

  def require_authentication
    Current.session = Session.find_by(id: cookies.signed[:session_id])
    return if Current.session&.expires_at&.future?

    Current.session = nil
    cookies.delete(:session_id)
    redirect_to new_session_path
  end
end
