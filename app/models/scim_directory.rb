class ScimDirectory < ApplicationRecord
  # The legacy provider lab is deliberately not bound to application accounts.
  belongs_to :organization, optional: true

  def scoped_users
    ScimUser.where(tenant_key: tenant_key, directory_key: directory_key)
  end

  def scoped_groups
    ScimGroup.where(tenant_key: tenant_key, directory_key: directory_key)
  end
end
