# frozen_string_literal: true

require "test_helper"
require "rack/mock"
require "securerandom"
require "scimable/rails/integration"

class ScimMutationJournalTest < ActiveSupport::TestCase
  self.use_transactional_tests = false
  ROOT = "/scim/v2"
  USER = "urn:ietf:params:scim:schemas:core:2.0:User"
  GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
  PATCH = "urn:ietf:params:scim:api:messages:2.0:PatchOp"

  class BrokenOutbox < Scim::MutationJournal
    private

    def persist_outbox(**)
      raise IOError, "Synthetic outbox failure"
    end
  end

  class BrokenAudit < Scim::MutationJournal
    private

    def persist_audit(_event)
      raise IOError, "Synthetic audit failure"
    end
  end

  setup do
    @audit_key = SecureRandom.random_bytes(32)
    @actor = "journal-actor-#{SecureRandom.hex(8)}"
    @org = Organization.create!(tenant_key: "journal-#{SecureRandom.hex(8)}", name: "Journal test")
    @directory = ScimDirectory.create!(tenant_key: @org.tenant_key, directory_key: "one", organization: @org)
    @other = ScimDirectory.create!(tenant_key: @org.tenant_key, directory_key: "two", organization: @org)
    @tokens = { SecureRandom.hex(32) => @directory, SecureRandom.hex(32) => @other }
    @journal = Scim::MutationJournal.new(audit_key: @audit_key)
    @app = build(@journal)
  end

  teardown do
    if @org
      events = Scim::OutboxEvent.where(organization_id: @org.id)
      Scim::AuditEvent.where(event_id: events.select(:event_id)).delete_all
      events.delete_all
      [ScimMembership, ScimGroup, ScimUser, ScimDirectory].each { |model| model.where(tenant_key: @org.tenant_key).delete_all }
      @org.destroy!
    end
  end

  test "journal stores projected create ids and scoped group and user mutations without payloads" do
    a = create_user("private-marker@example.test", query: "?attributes=userName")
    id = a.fetch("id")
    other = create_user("private-marker@example.test", token: @tokens.keys.last)
    g = request("POST", "/Groups", expected: 201, body: { schemas: [GROUP], displayName: "private-group", members: [{ value: id }] })
    gid = g.fetch("id")
    request("PATCH", "/Groups/#{gid}", expected: 200, body: { schemas: [PATCH], Operations: [{ op: "remove", path: "members[value eq #{id.to_json}]" }] })
    request("DELETE", "/Groups/#{gid}", expected: 204)
    request("DELETE", "/Users/#{id}", expected: 204)
    rows = Scim::OutboxEvent.pending.where(directory: @directory).order(:id)
    assert_equal [["user", "create", id], ["group", "create", gid], ["group", "patch", gid], ["group", "remove", gid], ["user", "remove", id]], rows.pluck(:resource_type, :operation, :scim_id)
    assert_equal [other.fetch("id")], Scim::OutboxEvent.pending.where(directory: @other).pluck(:scim_id)
    rows.each do |row|
      audit = Scim::AuditEvent.find_by!(event_id: row.event_id)
      assert_equal row.event_id, audit.payload.fetch("event_id")
      assert_equal "committed", audit.payload.fetch("outcome")
      assert_match(/\A[0-9a-f]{64}\z/, audit.payload.fetch("resource_ref"))
      refute_equal row.scim_id, audit.payload.fetch("resource_ref")
      refute_equal @org.tenant_key, audit.payload.dig("scope", "tenant_key")
      refute_equal @actor, audit.payload.fetch("actor_ref")
      refute_includes audit.payload.to_json, "private-marker"
      refute_includes row.attributes.to_json, "private-group"
    end
    assert_equal 0, @directory.scoped_users.count
    assert_equal 1, @other.scoped_users.count
  end

  test "journal failures rollback create and delete and do not commit audit rows" do
    [BrokenAudit, BrokenOutbox].each do |writer|
      @app = build(writer.new(audit_key: @audit_key))
      assert_no_difference ["Scim::AuditEvent.count", "Scim::OutboxEvent.count", "ScimUser.count"] do
        request("POST", "/Users", expected: 500, body: { schemas: [USER], userName: "rollback" })
      end
    end
    @app = build(@journal)
    id = create_user("keep-me").fetch("id")
    gid = request("POST", "/Groups", expected: 201, body: { schemas: [GROUP], displayName: "Keep", members: [{ value: id }] }).fetch("id")
    @app = build(BrokenOutbox.new(audit_key: @audit_key))
    assert_no_difference ["Scim::AuditEvent.count", "Scim::OutboxEvent.count", "ScimUser.count", "ScimMembership.count"] do
      request("DELETE", "/Users/#{id}", expected: 500)
    end
    assert_equal [id], request("GET", "/Groups/#{gid}", expected: 200).fetch("members").map { |m| m.fetch("value") }
    assert_equal id, request("GET", "/Users/#{id}", expected: 200).fetch("id")
  end

  test "rejected requests do not persist successful mutation events" do
    id = create_user("existing").fetch("id")
    assert_no_difference ["Scim::AuditEvent.count", "Scim::OutboxEvent.count"] do
      request("POST", "/Users", expected: 401, token: "invalid", body: { schemas: [USER], userName: "denied" })
      request("POST", "/Groups", expected: 400, token: @tokens.keys.last,
        body: { schemas: [GROUP], displayName: "Cross scope", members: [{ value: id }] })
      request("GET", "/Users/#{id}", expected: 200)
    end
    assert_raises(TypeError) { @journal.call(principal: principal(@directory), resource_type: :user, operation: :remove, resource_id: id, response: [204, {}, []]) }
  end

  private

  def principal(directory)
    Scimable::AuthenticatedPrincipal.new(scope: Scimable::Scope.new(tenant_key: directory.tenant_key,
      directory_key: directory.directory_key), actor_ref: @actor, compatibility_profile: :strict_rfc)
  end

  def build(journal)
    auth = Scimable::Authentication.new(verify: ->(token) { principal(@tokens.fetch(token)) if @tokens.key?(token) })
    config = Scimable::RailsIntegration.configure(authentication: auth,
      authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
      directory: ScimDirectory, membership: ScimMembership, mutation_journal: journal) do |c|
      c.resource :users, model: ScimUser, label: :user_name, folded_label: :name_key, active: :active
      c.resource :groups, model: ScimGroup, label: :display_name, folded_label: :name_key
    end
    config.build(mount_path: ROOT)
  end

  def create_user(name, token: @tokens.keys.first, query: "")
    request("POST", "/Users#{query}", token: token, expected: 201, body: { schemas: [USER], userName: name })
  end

  def request(method, path, expected:, token: @tokens.keys.first, body: nil)
    result = Rack::MockRequest.new(->(env) { @app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json", input: body ? JSON.generate(body) : "")
    assert_equal expected, result.status, result.body
    JSON.parse(result.body) unless result.body.empty?
  end
end
