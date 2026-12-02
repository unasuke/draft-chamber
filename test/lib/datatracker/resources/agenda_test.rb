# frozen_string_literal: true

require "test_helper"

class Datatracker::Resources::AgendaTest < ActiveSupport::TestCase
  test "find_by_meeting_number requests agenda-data and returns its body" do
    body = { "schedule" => [ { "sessionId" => 34837, "isBoF" => true } ] }
    response = Struct.new(:status, :body).new(200, body)
    client = Minitest::Mock.new
    client.expect(:get, response, [ "/api/meeting/124/agenda-data" ])

    result = Datatracker::Resources::Agenda.new(client).find_by_meeting_number("124")

    assert_equal body, result
    client.verify
  end

  test "find_by_meeting_number raises NotFoundError on 404" do
    response = Struct.new(:status, :body).new(404, "Not Found")
    client = Minitest::Mock.new
    client.expect(:get, response, [ "/api/meeting/1/agenda-data" ])

    assert_raises(Datatracker::NotFoundError) do
      Datatracker::Resources::Agenda.new(client).find_by_meeting_number("1")
    end
  end
end
