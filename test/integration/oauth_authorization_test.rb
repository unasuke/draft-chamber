# frozen_string_literal: true

require "test_helper"

class OauthAuthorizationTest < ActionDispatch::IntegrationTest
  include AuthTestHelper

  REDIRECT_URI = "https://client.example.com/callback"
  MCP_RESOURCE = "http://www.example.com/mcp"
  CODE_VERIFIER = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
  CODE_CHALLENGE = Base64.urlsafe_encode64(Digest::SHA256.digest(CODE_VERIFIER), padding: false)

  setup do
    sign_in_as(users(:alice))
    @application = create_application
  end

  # --- RFC 9207: Authorization Server Issuer Identification ---

  test "successful authorization response includes iss identical to the metadata issuer" do
    post "/oauth/authorize", params: authorization_params

    params = redirect_params
    assert params["code"].present?
    assert_equal "test-state", params["state"]
    assert_equal metadata["issuer"], params["iss"]
  end

  test "denied authorization response includes iss identical to the metadata issuer" do
    delete "/oauth/authorize", params: authorization_params

    params = redirect_params
    assert_equal "access_denied", params["error"]
    assert_equal "test-state", params["state"]
    assert_equal metadata["issuer"], params["iss"]
  end

  test "token endpoint responses do not include iss" do
    code = authorize

    exchange(code, code_verifier: "wrong-verifier-wrong-verifier-wrong-verifier")
    assert_response :bad_request
    assert_equal "invalid_grant", response.parsed_body["error"]
    assert_not response.parsed_body.key?("iss")

    exchange(code)
    assert_response :success
    assert_not response.parsed_body.key?("iss")
  end

  # --- PKCE ---

  test "public client without code_challenge is refused" do
    post "/oauth/authorize", params: authorization_params.except(:code_challenge, :code_challenge_method)

    assert_equal "invalid_request", redirect_params["error"]
  end

  test "confidential client without code_challenge is refused" do
    application = create_application(confidential: true)

    post "/oauth/authorize",
      params: authorization_params(application).except(:code_challenge, :code_challenge_method)

    assert_equal "invalid_request", redirect_params["error"]
  end

  # --- RFC 8707: Resource Indicators ---

  test "token issued for the requested resource is accepted by the MCP endpoint" do
    exchange(authorize, resource: MCP_RESOURCE)
    assert_response :success

    assert_mcp_accepts response.parsed_body["access_token"]
  end

  test "token defaults to the MCP resource when the client omits resource" do
    exchange(authorize(resource: nil))
    assert_response :success

    assert_mcp_accepts response.parsed_body["access_token"]
  end

  test "refreshed token keeps the resource" do
    exchange(authorize, resource: MCP_RESOURCE)

    post "/oauth/token", params: {
      grant_type: "refresh_token",
      client_id: @application.uid,
      refresh_token: response.parsed_body["refresh_token"],
      resource: MCP_RESOURCE
    }
    assert_response :success

    assert_mcp_accepts response.parsed_body["access_token"]
  end

  private

  def create_application(confidential: false)
    Doorkeeper::Application.create!(
      name: "Test Client",
      redirect_uri: REDIRECT_URI,
      confidential: confidential,
      scopes: "mcp"
    )
  end

  def authorization_params(application = @application, resource: MCP_RESOURCE)
    {
      client_id: application.uid,
      redirect_uri: REDIRECT_URI,
      response_type: "code",
      scope: "mcp",
      state: "test-state",
      code_challenge: CODE_CHALLENGE,
      code_challenge_method: "S256",
      resource: resource
    }.compact
  end

  def authorize(**options)
    post "/oauth/authorize", params: authorization_params(**options)
    redirect_params.fetch("code")
  end

  def exchange(code, **params)
    post "/oauth/token", params: {
      grant_type: "authorization_code",
      client_id: @application.uid,
      redirect_uri: REDIRECT_URI,
      code: code,
      code_verifier: CODE_VERIFIER
    }.merge(params)
  end

  def redirect_params
    assert_response :redirect
    location = URI.parse(response.location)
    assert_equal REDIRECT_URI, "#{location.scheme}://#{location.host}#{location.path}"
    URI.decode_www_form(location.query).to_h
  end

  def metadata
    get "/.well-known/oauth-authorization-server"
    response.parsed_body
  end

  def assert_mcp_accepts(token)
    post "/mcp",
      params: {
        jsonrpc: "2.0",
        id: 1,
        method: "initialize",
        params: {
          protocolVersion: "2025-11-25",
          capabilities: {},
          clientInfo: { name: "test", version: "1.0" }
        }
      }.to_json,
      headers: {
        "Content-Type" => "application/json",
        "Accept" => "application/json, text/event-stream",
        "Authorization" => "Bearer #{token}"
      }
    assert_response :success
  end
end
