# frozen_string_literal: true

require "json"
require "delegate"

# Temporary synthetic-lab diagnostics: never emit raw keys, values or errors.
module ScimLabDiagnostics
  MAX_BODY = 131_072
  CORE = "urn:ietf:params:scim:schemas:core:2.0:User"
  ENTERPRISE = "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User"
  ROOT_KEYS = (%w[schemas id externalId userName active name displayName nickName profileUrl title userType preferredLanguage locale timezone emails phoneNumbers ims photos addresses groups entitlements roles x509Certificates password meta] + [ENTERPRISE]).freeze
  NESTED_KEYS = %w[formatted familyName givenName middleName honorificPrefix honorificSuffix value type primary display $ref streetAddress locality region postalCode country employeeNumber costCenter organization division department manager resourceType created lastModified location version].freeze
  ERROR_TYPES = %w[invalidSyntax invalidValue invalidPath invalidFilter mutability noTarget uniqueness tooMany sensitive].freeze

  # Capture only bytes the application actually reads; authentication and
  # content-type validation still happen before the protocol reads the input.
  class Input < SimpleDelegator
    attr_reader :captured

    def initialize(input)
      super(input)
      @captured = +"".b
      @overflow = false
    end

    def read(*args)
      chunk = __getobj__.read(*args)
      if chunk.is_a?(String) && !@overflow
        if @captured.bytesize + chunk.bytesize <= MAX_BODY
          @captured << chunk.b
        else
          @overflow = true
          @captured.clear
        end
      end
      chunk
    end
  end

  def self.shape(value, depth: 0)
    case value
    when Hash
      return "object" if depth >= 3
      known = depth.zero? ? ROOT_KEYS : NESTED_KEYS
      fields = {}
      unknown = 0
      value.each do |key, item|
        canonical = known.find { |candidate| candidate.casecmp?(key) }
        if canonical
          fields[canonical] = if depth.zero? && canonical == "schemas" && item.is_a?(Array)
            item.first(8).map { |schema| schema == CORE ? "core_user" : schema == ENTERPRISE ? "enterprise_user" : "other" }.uniq
          else
            shape(item, depth: depth + 1)
          end
        else
          unknown += 1
        end
      end
      { fields: fields, unknown_fields: unknown }
    when Array
      return "array" if depth >= 3
      { items: value.first(8).map { |item| shape(item, depth: depth + 1) }.uniq, truncated: value.size > 8 }
    when String then "string"
    when TrueClass, FalseClass then "boolean"
    when NilClass then "null"
    when Numeric then "number"
    else "other"
    end
  end

  # Keep only fixed vocabulary, structural types and bounded counts. Never emit
  # a raw path (it can contain a member ID), unknown key, value or error detail.
  GROUP_PATCH_KEYS = %w[id schemas Operations op path value members displayName display type $ref externalId meta resourceType created lastModified location version].freeze
  GROUP_PATCH_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:PatchOp"
  GROUP_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:Group"

  def self.group_patch_shape(value, depth: 0, field: nil)
    case value
    when Hash
      return "object" if depth >= 6
      fields = {}
      unknown = 0
      value.each do |key, item|
        canonical = GROUP_PATCH_KEYS.find { |candidate| candidate == key }
        if canonical
          fields[canonical] = group_patch_shape(item, depth: depth + 1, field: canonical)
        else
          unknown += 1
        end
      end
      { fields: fields, unknown_fields: unknown }
    when Array
      return "array" if depth >= 6
      { items: value.first(8).map { |item| group_patch_shape(item, depth: depth + 1, field: field) }.uniq, truncated: value.size > 8 }
    when String
      case field
      when "op" then %w[add replace remove].include?(value.downcase) ? value.downcase : "other_op"
      when "path"
        if %w[members displayname externalid id].include?(value.downcase)
          value.downcase
        elsif /\Amembers\[value[ \t]+eq[ \t]+/i.match?(value)
          "member_equality_filter"
        else
          "other_path"
        end
      when "schemas"
        value == GROUP_PATCH_SCHEMA ? "patch_op" : value == GROUP_SCHEMA ? "core_group" : "other_schema"
      when "type" then value == "User" ? "User" : value == "Group" ? "Group" : "other_type"
      else "string"
      end
    when NilClass then "null"
    when TrueClass, FalseClass then "boolean"
    when Numeric then "number"
    else "other"
    end
  end

  def self.record(input, body, operation: :create)
    event = { replace: "scim_replace_rejected", group_patch: "scim_group_patch_rejected" }.fetch(operation, "scim_create_rejected")
    error_type = "other"
    if body.is_a?(Array) && body.length == 1 && body.first.is_a?(String) && body.first.bytesize <= 4096
      parsed = JSON.parse(body.first, max_nesting: 8)
      candidate = parsed.is_a?(Hash) ? parsed["scimType"] : nil
      error_type = candidate if ERROR_TYPES.include?(candidate)
    end
    payload = input.captured
    result = { event: event, status: 400, scim_type: error_type }
    result[:shape] = if payload.empty?
      "unavailable"
    else
      parsed = JSON.parse(payload, max_nesting: 32, allow_duplicate_key: false)
      operation == :group_patch ? group_patch_shape(parsed) : shape(parsed)
    end
    result
  rescue StandardError
    { event: event, status: 400, shape: "unavailable" }
  end
end
