Rails.application.routes.draw do
  root "home#show"
  resource :session, only: %i[new create destroy]
  get "up" => "rails/health#show", as: :rails_health_check
  get "ready" => "health#show"
  mount ScimAcceptance.new, at: "/scim/v2"
end
