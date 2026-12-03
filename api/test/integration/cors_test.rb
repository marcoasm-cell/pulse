require "test_helper"

class CorsTest < ActionDispatch::IntegrationTest
  APP = "http://tauri.localhost".freeze

  test "the apps' origins may call the api" do
    process :options, "/api/auth/login", headers: { "Origin" => APP, "Access-Control-Request-Method" => "POST",
      "Access-Control-Request-Headers" => "content-type" }
    assert_response :no_content
    assert_equal APP, response.headers["access-control-allow-origin"]
    assert_includes response.headers["access-control-allow-headers"], "Authorization"
    assert_includes response.headers["access-control-allow-methods"], "PATCH"

    get "/healthz", headers: { "Origin" => APP }
    assert_equal APP, response.headers["access-control-allow-origin"]
    assert_includes response.headers["vary"], "Origin"

    get "/api/me", headers: { "Origin" => "capacitor://localhost" }
    assert_response :unauthorized
    assert_equal "capacitor://localhost", response.headers["access-control-allow-origin"]
  end

  test "other origins may not" do
    process :options, "/api/auth/login", headers: { "Origin" => "https://evil.example", "Access-Control-Request-Method" => "POST" }
    assert_response :forbidden
    assert_nil response.headers["access-control-allow-origin"]

    get "/healthz", headers: { "Origin" => "https://evil.example" }
    assert_response :ok
    assert_nil response.headers["access-control-allow-origin"]
  end

  test "configured origins and non-api paths" do
    app = Pulse::Cors.new(->(_) { [ 200, {}, [ "ok" ] ] }, [ "https://pulse.example/" ])
    _, headers, = app.call(Rack::MockRequest.env_for("/api/projects", "HTTP_ORIGIN" => "https://pulse.example"))
    assert_equal "https://pulse.example", headers["access-control-allow-origin"]
    _, headers, = app.call(Rack::MockRequest.env_for("/projects", "HTTP_ORIGIN" => "https://pulse.example"))
    assert_nil headers["access-control-allow-origin"]
  end
end
