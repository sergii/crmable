require "test_helper"
require "digest"
require "uri"

class ScimAcceptanceTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false
  ROOT = "/scim/v2"
  USER = "urn:ietf:params:scim:schemas:core:2.0:User"
  GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
  PATCH = "urn:ietf:params:scim:api:messages:2.0:PatchOp"
  TOKENS = { "okta" => "a" * 48, "entra" => "b" * 48 }.freeze
  VARIABLES = %w[CRMABLE_SCIM_ENABLED CRMABLE_OKTA_TOKEN_SHA256 CRMABLE_ENTRA_TOKEN_SHA256].freeze

  setup do
    @previous = VARIABLES.to_h { |k| [k, ENV[k]] }
    ENV["CRMABLE_SCIM_ENABLED"] = "1"
    TOKENS.each { |name, token| ENV["CRMABLE_#{name.upcase}_TOKEN_SHA256"] = Digest::SHA256.hexdigest(token) }
    clean
    TOKENS.each_key { |name| ScimDirectory.create!(tenant_key: "r3-#{name}", directory_key: name) }
  end

  teardown do
    clean
  ensure
    @previous&.each { |k, v| ENV[k] = v }
  end

  test "both directories exercise core lifecycle matching and direct membership" do
    TOKENS.each_key do |name|
      request_scim(:get, "/ServiceProviderConfig", name, expected: 200)
      user = request_scim(:post, "/Users", name, expected: 201, data: { schemas: [USER], userName: "alice@example.test", active: true })
      id = user.fetch("id")
      path = "/Users/#{id}"
      query = URI.encode_www_form(filter: 'userName eq "alice@example.test"')
      assert_equal [id], request_scim(:get, "/Users?#{query}", name, expected: 200).fetch("Resources").map { |row| row.fetch("id") }
      request_scim(:post, "/Users", name, expected: 409, data: { schemas: [USER], userName: "alice@example.test" })
      assert_equal "updated@example.test", patch_scim(path, name, "replace", "userName", "updated@example.test").fetch("userName")
      refute patch_scim(path, name, "replace", "active", false).fetch("active")
      assert patch_scim(path, name, "replace", "active", true).fetch("active")
      group = request_scim(:post, "/Groups", name, expected: 201, data: { schemas: [GROUP], displayName: "Engineers" })
      group_path = "/Groups/#{group.fetch("id")}"
      assert_equal [id], patch_scim(group_path, name, "add", "members", [{ value: id }]).fetch("members").map { |row| row.fetch("value") }
      assert_empty patch_scim(group_path, name, "remove", "members[value eq #{id.to_json}]", nil, include_value: false).fetch("members")
      assert_equal 1, ScimUser.where(tenant_key: "r3-#{name}").count
      request_scim(:delete, path, name, expected: 204)
      request_scim(:get, path, name, expected: 404)
    end
  end

  test "credentials and directory boundaries fail closed" do
    user = request_scim(:post, "/Users", "okta", expected: 201, data: { schemas: [USER], userName: "isolated@example.test" })
    id = user.fetch("id")
    request_scim(:get, "/Users/#{id}", "entra", expected: 404)
    request_scim(:post, "/Groups", "entra", expected: 400, data: { schemas: [GROUP], displayName: "Denied", members: [{ value: id }] })
    assert_equal 0, request_scim(:get, "/Users", "entra", expected: 200).fetch("totalResults")
    request_scim(:get, "/Users", "invalid", expected: 401)
    ENV.delete("CRMABLE_OKTA_TOKEN_SHA256")
    request_scim(:get, "/Users", "okta", expected: 401)
    ENV["CRMABLE_OKTA_TOKEN_SHA256"] = ENV["CRMABLE_ENTRA_TOKEN_SHA256"]
    request_scim(:get, "/Users", "entra", expected: 401)
    ENV.delete("CRMABLE_SCIM_ENABLED")
    assert_equal "Not found", request_scim(:get, "/Users", "entra", expected: 404)
  end

  test "observed Okta profile is persisted without password and isolated" do
    payload = { schemas: [USER], userName: "alice@example.test",
      name: { givenName: "Alice", familyName: "Synthetic" },
      emails: [{ primary: true, value: "alice@example.test", type: "work" }],
      displayName: "Alice Synthetic", locale: "en_US", externalId: "External-A",
      groups: [], active: true, password: "synthetic-unused-password" }
    request_scim(:post, "/Users", "entra", expected: 400, data: payload)
    created = request_scim(:post, "/Users", "okta", expected: 201, data: payload)
    id = created.fetch("id")
    path = "/Users/#{id}"
    expected = JSON.parse(payload.except(:password, :schemas).to_json)
    assert_equal expected, created.slice(*expected.keys)
    refute created.key?("password")
    assert_equal expected, request_scim(:get, path, "okta", expected: 200).slice(*expected.keys)
    record = ScimUser.find_by!(tenant_key: "r3-okta", directory_key: "okta", scim_id: id)
    assert_equal "External-A", record.external_id
    assert_equal expected.slice("name", "emails", "displayName", "locale"), record.scim_profile
    refute_includes record.attributes.to_json, "synthetic-unused-password"
    query = URI.encode_www_form(filter: 'externalId eq "External-A"')
    assert_equal [id], request_scim(:get, "/Users?#{query}", "okta", expected: 200).fetch("Resources").map { |row| row.fetch("id") }
    assert_empty request_scim(:get, "/Users?#{query}", "entra", expected: 200).fetch("Resources")
    echoed = created.merge("name" => { "givenName" => "Updated by PUT", "familyName" => "Synthetic" },
      "meta" => { "resourceType" => "User", "location" => "https://example.test/untrusted-location" })
    replaced = request_scim(:put, path, "okta", expected: 200, data: echoed)
    assert_equal "Updated by PUT", replaced.dig("name", "givenName")
    assert_equal id, replaced.fetch("id")
    assert_equal created.fetch("meta"), replaced.fetch("meta")
    assert_equal replaced, request_scim(:get, path, "okta", expected: 200)
    assert_equal "Updated by PUT", record.reload.scim_profile.dig("name", "givenName")
    refute_includes record.attributes.to_json, "untrusted-location"
    request_scim(:put, path, "entra", expected: 400, data: echoed)
    assert_equal "Updated", patch_scim(path, "okta", "replace", "name.givenName", "Updated").dig("name", "givenName")
    request_scim(:get, path, "entra", expected: 404)
    request_scim(:put, path, "okta", expected: 400, data: payload)
    assert_equal "Updated", request_scim(:get, path, "okta", expected: 200).dig("name", "givenName")
    assert_equal 1, ScimUser.where(tenant_key: "r3-okta").count
    assert_equal 0, ScimUser.where(tenant_key: "r3-entra").count
  end

  private

  def clean
    [ScimMembership, ScimGroup, ScimUser, ScimDirectory].each { |model| model.where(tenant_key: %w[r3-okta r3-entra]).delete_all }
  end

  def request_scim(method, path, name, expected:, data: nil)
    process method, ROOT + path, params: data&.to_json,
      headers: { "Authorization" => "Bearer #{TOKENS.fetch(name, "invalid")}", "Content-Type" => "application/scim+json" }
    assert_equal expected, response.status, response.body.first(500)
    return nil if response.body.empty?
    return response.body unless response.media_type == "application/scim+json"

    JSON.parse(response.body)
  end

  def patch_scim(path, name, op, attribute, value, include_value: true)
    operation = { op: op, path: attribute }
    operation[:value] = value if include_value
    request_scim(:patch, path, name, expected: 200, data: { schemas: [PATCH], Operations: [operation] })
  end
end
