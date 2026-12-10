require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "normalizes email and hashes password" do
    user = User.create!(email_address: " Alice@Example.test ", password: "local-test-password")
    assert_equal "alice@example.test", user.email_address
    refute_equal "local-test-password", user.password_digest
    assert user.authenticate("local-test-password")
    refute user.authenticate("wrong")
    assert_raises ActiveRecord::RecordNotUnique do
      User.transaction(requires_new: true) do
        User.create!(email_address: "ALICE@example.test", password: "another-password")
      end
    end
  end
end
