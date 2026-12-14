# frozen_string_literal: true

require "test_helper"

class ScimIdentityFoundationTest < ActiveSupport::TestCase
  setup do
    @a = Organization.create!(tenant_key: "org-a", name: "Acme")
    @b = Organization.create!(tenant_key: "org-b", name: "Globex")
    @user = User.create!(email_address: "identity@example.test", password: "synthetic-test-password")
    @member_a = Membership.create!(organization: @a, user: @user)
    @member_b = Membership.create!(organization: @b, user: @user)
    @team_a = Team.create!(organization: @a, name: "Engineering")
    @team_b = Team.create!(organization: @b, name: "Engineering")
    @directory = ScimDirectory.create!(organization: @a, tenant_key: @a.tenant_key, directory_key: "okta")
    @other = ScimDirectory.create!(organization: @a, tenant_key: @a.tenant_key, directory_key: "entra")
    @unbound = ScimDirectory.create!(tenant_key: "lab-only", directory_key: "okta")
    @external_user = ScimUser.create!(tenant_key: @a.tenant_key, directory_key: "okta", scim_id: "u1",
      user_name: "identity@example.test", name_key: "identity@example.test", active: true)
    @external_group = ScimGroup.create!(tenant_key: @a.tenant_key, directory_key: "okta", scim_id: "g1",
      display_name: "Engineering", name_key: "engineering")
  end

  test "explicit mapping keeps external records and business accounts separate" do
    assert_empty Scim::IdentityLink.all
    link = Scim::RegisterMapping.identity(directory: @directory, scim_id: "u1", membership: @member_a)
    mapping = Scim::RegisterMapping.group(directory: @directory, scim_id: "g1", team: @team_a)
    assert_equal @member_a, link.membership
    assert_equal @team_a, mapping.team
    assert_equal [@a.id, @b.id].sort, @user.organizations.ids.sort
    @external_user.destroy!
    @external_group.destroy!
    assert Scim::IdentityLink.exists?(link.id)
    assert Scim::GroupMapping.exists?(mapping.id)
    assert User.exists?(@user.id)
    assert Membership.exists?(@member_b.id)
  end

  test "mapping rejects other organizations, missing scoped resources and unbound lab" do
    assert_raises(ArgumentError) { Scim::RegisterMapping.identity(directory: @directory, scim_id: "u1", membership: @member_b) }
    assert_raises(ArgumentError) { Scim::RegisterMapping.group(directory: @directory, scim_id: "g1", team: @team_b) }
    assert_raises(ActiveRecord::RecordNotFound) { Scim::RegisterMapping.identity(directory: @other, scim_id: "u1", membership: @member_a) }
    assert_raises(ActiveRecord::RecordNotFound) { Scim::RegisterMapping.group(directory: @other, scim_id: "g1", team: @team_a) }
    assert_raises(ArgumentError) { Scim::RegisterMapping.identity(directory: @unbound, scim_id: "u1", membership: @member_a) }
    assert_empty Scim::IdentityLink.all
    assert_empty Scim::GroupMapping.all
  end

  test "database rejects mismatched tenant binding and cross organization references" do
    assert_fk_rejected do
      ScimDirectory.create!(organization: @b, tenant_key: @a.tenant_key, directory_key: "bad")
    end
    assert_fk_rejected do
      Scim::IdentityLink.insert_all!([{ directory_id: @directory.id, organization_id: @a.id,
        scim_id: "u1", membership_id: @member_b.id }])
    end
    assert_fk_rejected do
      Scim::IdentityLink.insert_all!([{ directory_id: @directory.id, organization_id: @b.id,
        scim_id: "u1", membership_id: @member_b.id }])
    end
    assert_fk_rejected do
      Scim::IdentityLink.insert_all!([{ directory_id: @unbound.id, organization_id: @a.id,
        scim_id: "u1", membership_id: @member_a.id }])
    end
    assert_fk_rejected do
      Scim::GroupMapping.insert_all!([{ directory_id: @directory.id, organization_id: @a.id,
        scim_id: "g1", team_id: @team_b.id }])
    end
  end

  test "database enforces one identity binding per source" do
    link = Scim::RegisterMapping.identity(directory: @directory, scim_id: "u1", membership: @member_a)
    assert_raises(ActiveRecord::RecordNotUnique) do
      Scim::IdentityLink.transaction(requires_new: true) do
        Scim::IdentityLink.create!(directory: @directory, organization: @a, scim_id: "u1", membership: @member_a)
      end
    end
    assert_equal link.id, Scim::IdentityLink.find_by!(directory: @directory, scim_id: "u1").id
  end

  private

  def assert_fk_rejected(&block)
    assert_raises(ActiveRecord::InvalidForeignKey) do
      ApplicationRecord.transaction(requires_new: true, &block)
    end
  end
end
