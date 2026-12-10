require "test_helper"

class FoundationTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(email_address: "Alice@example.test", password: "local-test-password")
  end

  test "health and database readiness" do
    get rails_health_check_path
    assert_response :success
    get "/ready"
    assert_response :success
    assert_equal({ "status" => "ok" }, response.parsed_body)
  end

  test "local session lifecycle" do
    get root_path
    assert_redirected_to new_session_path
    post session_path, params: { email_address: " ALICE@example.test ", password: "wrong" }
    assert_response :unprocessable_entity
    assert_equal 0, @user.sessions.count
    assert_difference "Session.count", 1 do
      post session_path, params: { email_address: " ALICE@example.test ", password: "local-test-password" }
    end
    assert_redirected_to root_path
    get root_path
    assert_response :success
    assert_includes response.body, "alice@example.test"
    assert_difference "Session.count", -1 do
      delete session_path
    end
    assert_redirected_to new_session_path
    get root_path
    assert_redirected_to new_session_path
  end

  test "expired session denies access" do
    post session_path, params: { email_address: @user.email_address, password: "local-test-password" }
    @user.sessions.update_all(expires_at: 1.minute.ago)
    get root_path
    assert_redirected_to new_session_path
  end

  test "deleted session denies access" do
    post session_path, params: { email_address: @user.email_address, password: "local-test-password" }
    @user.sessions.delete_all
    get root_path
    assert_redirected_to new_session_path
  end
end
