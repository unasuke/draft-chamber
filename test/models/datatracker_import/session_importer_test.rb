# frozen_string_literal: true

require "test_helper"

class DatatrackerImport::SessionImporterTest < ActiveSupport::TestCase
  class FakeAgenda
    attr_accessor :data, :error
    attr_reader :requested

    def initialize
      @data = { "schedule" => [] }
      @requested = []
    end

    def find_by_meeting_number(number)
      @requested << number
      raise error.new(response: nil) if error
      data
    end
  end

  setup do
    @mock_client = Minitest::Mock.new
    @mock_sessions_resource = Minitest::Mock.new
    @mock_client.expect(:sessions, @mock_sessions_resource)
    @agenda = FakeAgenda.new
    @mock_client.expect(:agenda, @agenda)
    @importer = DatatrackerImport::SessionImporter.new(client: @mock_client)
  end

  test "imports sessions for a meeting" do
    api_objects = [
      {
        "id" => 50000,
        "meeting" => meetings(:ietf124).resource_uri,
        "group" => groups(:tls).resource_uri,
        "name" => "tls-new",
        "purpose" => "regular",
        "requested_duration" => "1:30:00",
        "on_agenda" => true,
        "remote_instructions" => "https://meetecho.ietf.org/tls",
        "attendees" => 100,
        "resource_uri" => "/api/v1/meeting/session/50000/"
      }
    ]

    mock_response = Minitest::Mock.new
    mock_response.expect(:objects, api_objects)
    mock_response.expect(:next_page?, false)
    @mock_sessions_resource.expect(:list, mock_response) { true }

    assert_difference "Session.count", 1 do
      stats = @importer.import(meeting_number: "124")
      assert_equal 1, stats[:created]
    end

    session = Session.find_by(datatracker_id: 50000)
    assert_equal meetings(:ietf124), session.meeting
    assert_equal groups(:tls), session.group
    assert_equal "tls-new", session.name
  end

  test "skips session when meeting is not found" do
    api_objects = [
      {
        "id" => 50001,
        "meeting" => "/api/v1/meeting/meeting/999/",
        "group" => groups(:tls).resource_uri,
        "name" => "orphan",
        "purpose" => "regular",
        "requested_duration" => "1:00:00",
        "on_agenda" => true,
        "remote_instructions" => nil,
        "attendees" => nil,
        "resource_uri" => "/api/v1/meeting/session/50001/"
      }
    ]

    mock_response = Minitest::Mock.new
    mock_response.expect(:objects, api_objects)
    mock_response.expect(:next_page?, false)
    @mock_sessions_resource.expect(:list, mock_response) { true }

    assert_no_difference "Session.count" do
      stats = @importer.import(meeting_number: "999")
      assert_equal 1, stats[:errors]
    end
  end

  test "allows nil group" do
    api_objects = [
      {
        "id" => 50002,
        "meeting" => meetings(:ietf124).resource_uri,
        "group" => nil,
        "name" => "plenary",
        "purpose" => "plenary",
        "requested_duration" => "2:00:00",
        "on_agenda" => true,
        "remote_instructions" => nil,
        "attendees" => nil,
        "resource_uri" => "/api/v1/meeting/session/50002/"
      }
    ]

    mock_response = Minitest::Mock.new
    mock_response.expect(:objects, api_objects)
    mock_response.expect(:next_page?, false)
    @mock_sessions_resource.expect(:list, mock_response) { true }

    assert_difference "Session.count", 1 do
      @importer.import(meeting_number: "124")
    end

    session = Session.find_by(datatracker_id: 50002)
    assert_nil session.group
  end

  test "imports groups missing from the database and links sessions to them" do
    bof_uri = "/api/v1/group/group/6100/"
    stub_sessions_list([ session_object(id: 50003, group: bof_uri) ])

    groups_resource = Minitest::Mock.new
    groups_response = Minitest::Mock.new
    groups_response.expect(:objects, [ group_object(acronym: "newbof", resource_uri: bof_uri) ])
    groups_response.expect(:next_page?, false)
    groups_resource.expect(:list, groups_response) { |params| params[:id__in] == "6100" }
    @mock_client.expect(:groups, groups_resource)

    @importer.import(meeting_number: "124")

    assert_equal "newbof", Session.find_by(datatracker_id: 50003).group.acronym
    groups_resource.verify
  end

  test "does not fetch groups that already exist" do
    stub_sessions_list([ session_object(id: 50004, group: groups(:tls).resource_uri) ])

    @importer.import(meeting_number: "124")

    assert_equal groups(:tls), Session.find_by(datatracker_id: 50004).group
    @mock_client.verify
  end

  test "imports sessions without group when fetching missing groups fails" do
    stub_sessions_list([ session_object(id: 50005, group: "/api/v1/group/group/6101/") ])
    @mock_client.expect(:groups, failing_resource(Datatracker::ServerError))

    assert_difference "Session.count", 1 do
      @importer.import(meeting_number: "124")
    end

    assert_nil Session.find_by(datatracker_id: 50005).group
  end

  test "raises rate limit error from fetching missing groups" do
    stub_sessions_list([ session_object(id: 50006, group: "/api/v1/group/group/6102/") ])
    @mock_client.expect(:groups, failing_resource(Datatracker::RateLimitError))

    assert_raises(Datatracker::RateLimitError) do
      @importer.import(meeting_number: "124")
    end
  end

  test "marks sessions flagged isBoF in agenda-data as bof" do
    stub_sessions_list([
      session_object(id: 50007, group: groups(:tls).resource_uri),
      session_object(id: 50008, group: groups(:quic).resource_uri),
      session_object(id: 50009, group: groups(:quic).resource_uri)
    ])
    @agenda.data = {
      "schedule" => [
        { "sessionId" => 50007, "isBoF" => true },
        { "sessionId" => 50008, "isBoF" => false }
      ]
    }

    @importer.import(meeting_number: "124")

    assert_equal [ "124" ], @agenda.requested
    assert Session.find_by(datatracker_id: 50007).bof
    assert_not Session.find_by(datatracker_id: 50008).bof
    assert_not Session.find_by(datatracker_id: 50009).bof, "sessions missing from the agenda are not BOFs"
  end

  test "keeps bof when agenda-data is not found" do
    existing = sessions(:tls_at_124)
    existing.update!(bof: true)
    stub_sessions_list([ session_object(id: existing.datatracker_id, group: groups(:tls).resource_uri).merge("resource_uri" => existing.resource_uri) ])
    @agenda.error = Datatracker::NotFoundError

    @importer.import(meeting_number: "124")

    assert existing.reload.bof
  end

  test "keeps bof when agenda-data has no isBoF" do
    existing = sessions(:tls_at_124)
    existing.update!(bof: true)
    stub_sessions_list([ session_object(id: existing.datatracker_id, group: groups(:tls).resource_uri).merge("resource_uri" => existing.resource_uri) ])
    @agenda.data = { "schedule" => [ { "sessionId" => existing.datatracker_id, "is_bof" => false } ] }

    @importer.import(meeting_number: "124")

    assert existing.reload.bof
  end

  test "raises rate limit error from agenda-data" do
    stub_sessions_list([ session_object(id: 50010, group: groups(:tls).resource_uri) ])
    @agenda.error = Datatracker::RateLimitError

    assert_raises(Datatracker::RateLimitError) do
      @importer.import(meeting_number: "124")
    end
  end

  test "does not fetch agenda-data for interim meetings" do
    interim = meetings(:interim_tls)
    stub_sessions_list([ session_object(id: 50011, group: groups(:tls).resource_uri, meeting: interim.resource_uri) ])

    @importer.import(meeting_number: interim.number)

    assert_empty @agenda.requested
    assert_not Session.find_by(datatracker_id: 50011).bof
  end

  private

  def stub_sessions_list(objects)
    mock_response = Minitest::Mock.new
    mock_response.expect(:objects, objects)
    mock_response.expect(:next_page?, false)
    @mock_sessions_resource.expect(:list, mock_response) { true }
  end

  def session_object(id:, group:, meeting: meetings(:ietf124).resource_uri)
    {
      "id" => id,
      "meeting" => meeting,
      "group" => group,
      "name" => "",
      "purpose" => "regular",
      "requested_duration" => "1:00:00",
      "on_agenda" => true,
      "remote_instructions" => nil,
      "attendees" => nil,
      "resource_uri" => "/api/v1/meeting/session/#{id}/"
    }
  end

  def group_object(acronym:, resource_uri:)
    {
      "acronym" => acronym,
      "name" => acronym.upcase,
      "type" => "/api/v1/name/grouptypename/wg/",
      "state" => "/api/v1/name/groupstatename/bof/",
      "description" => nil,
      "list_email" => nil,
      "list_archive" => nil,
      "parent" => nil,
      "resource_uri" => resource_uri
    }
  end

  def failing_resource(error_class)
    resource = Object.new
    resource.define_singleton_method(:list) { |_params| raise error_class.new(response: nil) }
    resource
  end
end
