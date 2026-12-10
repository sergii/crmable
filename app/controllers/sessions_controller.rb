class SessionsController < ApplicationController
  skip_before_action :require_authentication, only: %i[new create]
  rate_limit to: 10, within: 3.minutes, only: :create

  def new
  end

  def create
    if (user = User.authenticate_by(params.permit(:email_address, :password)))
      Session.find_by(id: cookies.signed[:session_id])&.destroy!
      reset_session
      Current.session = user.sessions.create!(expires_at: 12.hours.from_now)
      cookies.signed[:session_id] = { value: Current.session.id, expires: Current.session.expires_at,
        httponly: true, same_site: :lax, secure: Rails.env.production? }
      redirect_to root_path, status: :see_other
    else
      flash.now[:alert] = "Invalid email or password."
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    Current.session.destroy!
    Current.session = nil
    cookies.delete(:session_id)
    reset_session
    redirect_to new_session_path, status: :see_other
  end
end
