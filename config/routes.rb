Rails.application.routes.draw do
  root "home#show"
  resource :session, only: %i[new create destroy]
  get "organizations/:organization_id", to: "organization_access#show"
  get "organizations/:organization_id/teams/:team_id", to: "organization_access#team"
  get "up" => "rails/health#show", as: :rails_health_check
  get "ready" => "health#show"
  mount ScimAcceptance.new, at: "/scim/v2"
end
