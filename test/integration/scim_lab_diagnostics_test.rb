# frozen_string_literal: true
require "test_helper"
require_relative "../../script/scim-lab-diagnostics"
require "stringio"

class ScimLabDiagnosticsTest < ActiveSupport::TestCase
  test "capture does not modify bytes and emits only known keys and types" do
    secret = "never-export-unique-secret"
    document = { "schemas" => [ScimLabDiagnostics::CORE, secret], "userName" => secret,
      "name" => { "givenName" => secret, secret => secret }, "password" => secret,
      "emails" => [{ "value" => secret, "primary" => true }], secret => secret }
    raw = JSON.generate(document)
    input = ScimLabDiagnostics::Input.new(StringIO.new(raw))
    assert_equal raw, input.read(ScimLabDiagnostics::MAX_BODY + 1)
    result = ScimLabDiagnostics.record(input, [JSON.generate("scimType" => "invalidValue", "detail" => secret)])
    assert_equal "invalidValue", result[:scim_type]
    assert_equal "scim_create_rejected", result[:event]
    replacement = ScimLabDiagnostics.record(input, [JSON.generate("scimType" => "invalidValue", "detail" => secret)], operation: :replace)
    assert_equal "scim_replace_rejected", replacement[:event]
    assert_equal result[:shape], replacement[:shape]
    refute_includes JSON.generate(replacement), secret
    assert_equal "string", result[:shape][:fields]["userName"]
    assert_equal ["core_user", "other"], result[:shape][:fields]["schemas"]
    assert_equal 1, result[:shape][:unknown_fields]
    assert_equal 1, result[:shape][:fields]["name"][:unknown_fields]
    refute_includes JSON.generate(result), secret
  end

  test "unread oversized and malformed data are unavailable" do
    input = ScimLabDiagnostics::Input.new(StringIO.new("x" * (ScimLabDiagnostics::MAX_BODY + 1)))
    assert_equal "unavailable", ScimLabDiagnostics.record(input, [])[:shape]
    input.read(ScimLabDiagnostics::MAX_BODY + 1)
    assert_equal "unavailable", ScimLabDiagnostics.record(input, [])[:shape]
    malformed = ScimLabDiagnostics::Input.new(StringIO.new("{"))
    malformed.read
    assert_equal "unavailable", ScimLabDiagnostics.record(malformed, [])[:shape]
  end
  test "group PATCH diagnostics retain structural operation evidence without raw values" do
    secret = "fixture-sensitive-identifier"
    payload = { "schemas" => [ScimLabDiagnostics::GROUP_PATCH_SCHEMA],
      "Operations" => [
        { "op" => "ADD", "path" => "members", "value" => [{ "value" => secret, "display" => secret, "$ref" => secret, "type" => "User", secret => secret }] },
        { "op" => "remove", "path" => "members[value eq \"#{secret}\"]" },
        { "op" => "replace", "path" => secret, "value" => { "id" => secret, "meta" => { "location" => secret } } }
      ] }
    raw = JSON.generate(payload)
    input = ScimLabDiagnostics::Input.new(StringIO.new(raw))
    assert_equal raw, input.read
    result = ScimLabDiagnostics.record(input, [JSON.generate("scimType" => "invalidValue", "detail" => secret)], operation: :group_patch)
    assert_equal "scim_group_patch_rejected", result[:event]
    assert_equal "invalidValue", result[:scim_type]
    ops = result.dig(:shape, :fields, "Operations", :items)
    assert_equal %w[add remove replace], ops.map { |op| op[:fields]["op"] }
    assert_equal %w[members member_equality_filter other_path], ops.map { |op| op[:fields]["path"] }
    member = ops.first.dig(:fields, "value", :items, 0)
    assert_equal "string", member.dig(:fields, "$ref")
    assert_equal "User", member.dig(:fields, "type")
    assert_equal 1, member[:unknown_fields]
    refute_includes JSON.generate(result), secret
  end

  test "group PATCH diagnostics refuse duplicate keys and malformed JSON" do
    input = ScimLabDiagnostics::Input.new(StringIO.new('{"Operations":[],"Operations":[]}'))
    input.read
    assert_equal "unavailable", ScimLabDiagnostics.record(input, [], operation: :group_patch)[:shape]
  end
end
