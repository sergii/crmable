# Optional local development account; no default password.
if Rails.env.development? && ENV["CRMABLE_DEMO_EMAIL"].present? && ENV["CRMABLE_DEMO_PASSWORD"].present?
  User.find_or_create_by!(email_address: ENV.fetch("CRMABLE_DEMO_EMAIL")) do |user|
    user.password = ENV.fetch("CRMABLE_DEMO_PASSWORD")
  end
end
