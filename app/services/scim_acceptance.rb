# frozen_string_literal: true

require "digest"
require "scimable/rails/integration"

# Disposable acceptance host. No SCIM identity is linked to a local login.
class ScimAcceptance
  ROOT = "/scim/v2"
  DIRECTORIES = {
    "okta" => ["CRMABLE_OKTA_TOKEN_SHA256", :okta],
    "entra" => ["CRMABLE_ENTRA_TOKEN_SHA256", :entra_id]
  }.freeze

  def initialize
    @lock = Mutex.new
  end

  def call(env)
    return [404, { "content-type" => "text/plain", "cache-control" => "no-store" }, ["Not found"]] unless ENV["CRMABLE_SCIM_ENABLED"] == "1"

    @lock.synchronize { @app ||= build }.call(env)
  end

  private

  def principal(token)
    return unless token.bytesize.between?(32, 512)
    digest = Digest::SHA256.hexdigest(token)
    matches = DIRECTORIES.filter_map do |directory, (variable, profile)|
      expected = ENV[variable]
      next unless expected && /\A[0-9a-f]{64}\z/.match?(expected)
      next unless ActiveSupport::SecurityUtils.secure_compare(digest, expected)
      [directory, profile]
    end
    return unless matches.one?

    directory, profile = matches.first
    Scimable::AuthenticatedPrincipal.new(
      scope: Scimable::Scope.new(tenant_key: "r3-#{directory}", directory_key: directory),
      actor_ref: "provider-#{directory}", compatibility_profile: profile
    )
  end

  def authorized?(principal)
    directory = principal.scope.directory_key
    DIRECTORIES.key?(directory) &&
      principal.scope.tenant_key == "r3-#{directory}" &&
      principal.actor_ref == "provider-#{directory}" &&
      principal.compatibility_profile == DIRECTORIES.fetch(directory).last
  end

  def build
    config = Scimable::RailsIntegration.configure(
      authentication: Scimable::Authentication.new(verify: method(:principal)),
      authorize: ->(principal:, resource_type:, operation:, **) {
        authorized?(principal) && %i[users groups].include?(resource_type) &&
          %i[list fetch create replace patch remove].include?(operation)
      },
      authorize_discovery: ->(principal:) { authorized?(principal) },
      directory: ScimDirectory,
      membership: ScimMembership,
      ignore_okta_create_password: true
    ) do |c|
      c.resource :users, model: ScimUser, label: :user_name, folded_label: :name_key, active: :active,
        external_id: :external_id, profile: :scim_profile
      c.resource :groups, model: ScimGroup, label: :display_name, folded_label: :name_key
    end
    config.build(mount_path: ROOT)
  end
end
