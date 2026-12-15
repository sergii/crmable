# frozen_string_literal: true

require "test_helper"
require "rack/mock"
require "securerandom"
require "scimable/rails/integration"

class ScimAccessReconciliationTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false
  ROOT = "/scim/v2"
  USER = "urn:ietf:params:scim:schemas:core:2.0:User"
  GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
  PATCH = "urn:ietf:params:scim:api:messages:2.0:PatchOp"

  setup do
    key = SecureRandom.hex(8)
    @org = Organization.create!(tenant_key: "reconcile-#{key}", name: "Managed")
    @other_org = Organization.create!(tenant_key: "other-#{key}", name: "Independent")
    @user = User.create!(email_address: "reconcile-#{key}@example.test", password: "synthetic-password")
    @member = Membership.create!(organization: @org, user: @user)
    @other_member = Membership.create!(organization: @other_org, user: @user)
    @team = Team.create!(organization: @org, name: "Engineering")
    @foreign_team = Team.create!(organization: @other_org, name: "Engineering")
    @directory = ScimDirectory.create!(organization: @org, tenant_key: @org.tenant_key, directory_key: "one")
    @other_directory = ScimDirectory.create!(organization: @org, tenant_key: @org.tenant_key, directory_key: "two")
    @tokens = { SecureRandom.hex(32) => @directory, SecureRandom.hex(32) => @other_directory }
    auth = Scimable::Authentication.new(verify: ->(token) {
      d = @tokens[token]
      if d
        Scimable::AuthenticatedPrincipal.new(scope: Scimable::Scope.new(tenant_key: d.tenant_key,
          directory_key: d.directory_key), actor_ref: "synthetic", compatibility_profile: :strict_rfc)
      end
    })
    config = Scimable::RailsIntegration.configure(authentication: auth, authorize: ->(**) { true },
      authorize_discovery: ->(**) { true }, directory: ScimDirectory, membership: ScimMembership,
      mutation_journal: Scim::MutationJournal.new(audit_key: SecureRandom.random_bytes(32))) do |c|
      c.resource :users, model: ScimUser, label: :user_name, folded_label: :name_key, active: :active
      c.resource :groups, model: ScimGroup, label: :display_name, folded_label: :name_key
    end
    @scim_app = config.build(mount_path: ROOT)
    manual(@other_member)
    post session_path, params: { email_address: @user.email_address, password: "synthetic-password" }
    assert_redirected_to root_path
  end

  teardown do
    if @org
      AccessGrant.where(organization_id: [@org.id, @other_org.id]).delete_all
      [Scim::IdentityLink, Scim::GroupMapping].each { |model| model.where(organization_id: @org.id).delete_all }
      events = Scim::OutboxEvent.where(organization_id: @org.id)
      Scim::AuditEvent.where(event_id: events.select(:event_id)).delete_all
      events.delete_all
      [ScimMembership, ScimGroup, ScimUser, ScimDirectory].each { |model| model.where(tenant_key: @org.tenant_key).delete_all }
      Team.where(organization_id: [@org.id, @other_org.id]).delete_all
      Membership.where(organization_id: [@org.id, @other_org.id]).delete_all
      Array(@benchmark_users).each(&:destroy!)
      @user.destroy!
      @org.destroy!
      @other_org.destroy!
    end
  end

  test "explicit linking and live session policy survive deactivate reactivate and delete" do
    id = user_id
    org_status(@org, 404)
    org_status(@other_org, 200)
    Scim::RegisterMapping.identity(directory: @directory, scim_id: id, membership: @member)
    org_status(@org, 200)
    drain
    patch_user(id, false)
    assert AccessGrant.exists?(directory: @directory, source_kind: "identity", source_key: id)
    org_status(@org, 404) # Deny before the outbox worker runs.
    org_status(@other_org, 200)
    assert_equal 1, @user.sessions.count
    drain
    refute AccessGrant.exists?(directory: @directory, source_kind: "identity", source_key: id)
    patch_user(id, true)
    org_status(@org, 404) # A missing grant cannot be inferred from the source alone.
    drain
    org_status(@org, 200)
    scim("DELETE", "/Users/#{id}", expected: 204)
    org_status(@org, 404)
    drain
    assert Scim::IdentityLink.exists?(directory: @directory, scim_id: id)
    assert_empty AccessGrant.where(directory: @directory)
    org_status(@other_org, 200)
  end

  test "independent manual and directory group grants are not revoked together" do
    id = user_id
    gid = group_id(id)
    Scim::RegisterMapping.identity(directory: @directory, scim_id: id, membership: @member)
    Scim::RegisterMapping.group(directory: @directory, scim_id: gid, team: @team)
    token2 = @tokens.keys.last
    id2 = user_id(token: token2)
    gid2 = group_id(id2, token: token2)
    Scim::RegisterMapping.identity(directory: @other_directory, scim_id: id2, membership: @member)
    Scim::RegisterMapping.group(directory: @other_directory, scim_id: gid2, team: @team)
    manual(@member, team: @team)
    team_status(200)
    assert_equal 3, AccessGrant.where(membership: @member, team: @team).count
    scim("PATCH", "/Groups/#{gid}", expected: 200,
      body: { schemas: [PATCH], Operations: [{ op: "remove", path: "members[value eq #{id.to_json}]" }] })
    drain
    assert_equal 2, AccessGrant.where(membership: @member, team: @team).count
    team_status(200)
    scim("DELETE", "/Groups/#{gid2}", token: token2, expected: 204)
    drain(@other_directory)
    assert_equal ["manual"], AccessGrant.where(membership: @member, team: @team).pluck(:source_kind)
    team_status(200)
    AccessGrant.where(membership: @member, team: @team, source_kind: "manual").delete_all
    team_status(404)
    assert Scim::GroupMapping.exists?(directory: @other_directory, scim_id: gid2)
    org_status(@org, 200)
    get "/organizations/#{@org.id}/teams/#{@foreign_team.id}"
    assert_response :not_found
  end

  test "mapping changes reconcile synchronously and group removal denies before drain" do
    id = user_id
    gid = group_id(id)
    Scim::RegisterMapping.identity(directory: @directory, scim_id: id, membership: @member)
    Scim::RegisterMapping.group(directory: @directory, scim_id: gid, team: @team)
    drain
    team_status(200)
    scim("PATCH", "/Groups/#{gid}", expected: 200,
      body: { schemas: [PATCH], Operations: [{ op: "remove", path: "members[value eq #{id.to_json}]" }] })
    team_status(404)
    scim("PATCH", "/Groups/#{gid}", expected: 200,
      body: { schemas: [PATCH], Operations: [{ op: "add", path: "members", value: [{ value: id }] }] })
    drain
    team_status(200)
    Scim::RegisterMapping.remove_group(directory: @directory, scim_id: gid, team: @team)
    team_status(404)
    Scim::RegisterMapping.group(directory: @directory, scim_id: gid, team: @team)
    team_status(200)
    Scim::RegisterMapping.remove_identity(directory: @directory, scim_id: id)
    org_status(@org, 404)
    assert_empty AccessGrant.where(directory: @directory)
  end

  test "failed acknowledgement rolls back grants and repeated or reordered events converge" do
    id = user_id
    Scim::RegisterMapping.identity(directory: @directory, scim_id: id, membership: @member)
    drain
    patch_user(id, false)
    pending = Scim::OutboxEvent.pending.where(directory: @directory).count
    assert_raises(IOError) do
      Scim::ProcessOutbox.call(directory_id: @directory.id, reconcile: ->(directory) {
        Scim::ReconcileDirectory.reconcile_locked!(directory)
        raise IOError, "Synthetic worker failure"
      })
    end
    assert_equal pending, Scim::OutboxEvent.pending.where(directory: @directory).count
    assert AccessGrant.exists?(directory: @directory, source_kind: "identity")
    org_status(@org, 404)
    patch_user(id, true)
    # Even an older deactivation signal reconciles the latest active state.
    assert_equal 1, Scim::ProcessOutbox.call(directory_id: @directory.id, limit: 1)
    org_status(@org, 200)
    drain
    assert_equal 0, drain
    assert_equal 1, AccessGrant.where(directory: @directory, source_kind: "identity").count
  end

  test "concurrent workers serialize and acknowledge each signal once" do
    id = user_id
    Scim::RegisterMapping.identity(directory: @directory, scim_id: id, membership: @member)
    drain
    patch_user(id, false)
    gate = Queue.new
    workers = 2.times.map do
      Thread.new do
        gate.pop
        Rails.application.executor.wrap { Scim::ProcessOutbox.call(directory_id: @directory.id) }
      end
    end
    2.times { gate << true }
    assert_equal [0, 1], workers.map(&:value).sort
    assert_empty Scim::OutboxEvent.pending.where(directory: @directory)
    assert_empty AccessGrant.where(directory: @directory)
  end

  test "database forbids duplicate sources and cross organization grants" do
    manual(@member)
    assert_raises(ActiveRecord::RecordNotUnique) { manual(@member) }
    assert_raises(ActiveRecord::InvalidForeignKey) { manual(@member, team: @foreign_team) }
    assert_raises(ActiveRecord::InvalidForeignKey) do
      AccessGrant.create!(organization: @other_org, membership: @other_member, directory: @directory,
        source_kind: "identity", source_key: "foreign")
    end
    assert_raises(ActiveRecord::StatementInvalid) do
      AccessGrant.create!(organization: @org, membership: @member, directory: @directory,
        source_kind: "manual", source_key: "manual")
    end
  end

  if ENV["CRMABLE_CLOSEOUT_BENCHMARK"] == "1"
    test "bounded production-like directory mutation and access benchmark" do
      @benchmark_users = []
      id = user_id
      Scim::RegisterMapping.identity(directory: @directory, scim_id: id, membership: @member)
      seeded = 1
      reports = []
      clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      measure = ->(work) {
        queries = 0
        subscriber = ->(*args) {
          event = args.last
          queries += 1 unless event[:cached] || %w[SCHEMA TRANSACTION].include?(event[:name])
        }
        start = clock.call
        ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { work.call }
        [(clock.call - start) * 1000, queries]
      }
      [50, 200].each do |size|
        while seeded < size
          email = "benchmark-#{@org.id}-#{seeded}@example.test"
          user = User.create!(email_address: email, password: "synthetic-password")
          @benchmark_users << user
          member = Membership.create!(organization: @org, user: user)
          sid = scim("POST", "/Users", expected: 201, body: { schemas: [USER], userName: email }).fetch("id")
          Scim::RegisterMapping.identity(directory: @directory, scim_id: sid, membership: member)
          seeded += 1
        end
        drain while Scim::OutboxEvent.pending.where(directory: @directory).exists?
        assert_equal size, AccessGrant.where(directory: @directory, source_kind: "identity").count
        samples = Hash.new { |h, k| h[k] = [] }
        13.times do |i|
          active = i.odd?
          mutation = measure.call(-> { patch_user(id, active) })
          decision = measure.call(-> { org_status(@org, 404) })
          reconcile = measure.call(-> { assert_equal 1, drain })
          restored = measure.call(-> { org_status(@org, active ? 200 : 404) })
          org_status(@other_org, 200)
          next if i < 3
          { mutation: mutation, pre_reconcile_authorization: decision,
            reconcile: reconcile, post_reconcile_authorization: restored }.each { |k, v| samples[k] << v }
        end
        samples.each do |work, rows|
          ms, sql = rows.transpose
          sorted = ms.sort
          reports << { directory_users: size, workload: work, samples: rows.size,
            warmups: 3, p50_ms: sorted[(rows.size * 0.5).ceil - 1].round(3),
            p95_ms: sorted[(rows.size * 0.95).ceil - 1].round(3), sql_max: sql.max }
        end
        patch_user(id, true)
        drain
        org_status(@org, 200)
      end
      report = { ruby: RUBY_VERSION, rails: Rails.version, scimable: ENV.fetch("CRMABLE_EXPECTED_SCIMABLE_SHA"),
        database: ActiveRecord::Base.connection_pool.with_connection(&:adapter_name), measurements: reports }
      File.write(ENV.fetch("CRMABLE_BENCHMARK_OUTPUT"), JSON.pretty_generate(report) + "\n")
      puts "CRMABLE_BENCHMARK #{JSON.generate(report)}"
    end
  end

  private

  def manual(member, team: nil)
    AccessGrant.create!(organization_id: member.organization_id, membership: member, team: team,
      source_kind: "manual", source_key: "manual")
  end

  def org_status(org, expected)
    get "/organizations/#{org.id}"
    assert_response expected
  end

  def team_status(expected)
    get "/organizations/#{@org.id}/teams/#{@team.id}"
    assert_response expected
  end

  def user_id(token: @tokens.keys.first)
    scim("POST", "/Users", token: token, expected: 201,
      body: { schemas: [USER], userName: @user.email_address }).fetch("id")
  end

  def group_id(id, token: @tokens.keys.first)
    scim("POST", "/Groups", token: token, expected: 201,
      body: { schemas: [GROUP], displayName: "Engineering", members: [{ value: id }] }).fetch("id")
  end

  def patch_user(id, active)
    scim("PATCH", "/Users/#{id}", expected: 200,
      body: { schemas: [PATCH], Operations: [{ op: "replace", path: "active", value: active }] })
  end

  def drain(directory = @directory)
    Scim::ProcessOutbox.call(directory_id: directory.id)
  end

  def scim(method, path, expected:, token: @tokens.keys.first, body: nil)
    response = Rack::MockRequest.new(->(env) { @scim_app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json", input: body ? JSON.generate(body) : "")
    assert_equal expected, response.status, response.body
    JSON.parse(response.body) unless response.body.empty?
  end
end
