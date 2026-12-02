# frozen_string_literal: true

class ListSessionsTool < MCP::Tool
  description "List sessions for a specific IETF meeting, optionally filtered by group or by whether the session was a BOF"

  input_schema(
    properties: {
      meeting_number: {
        type: "string",
        description: "Meeting number (e.g. '124')"
      },
      group_acronym: {
        type: "string",
        description: "Filter by group acronym (e.g. 'tls')"
      },
      bof: {
        type: "boolean",
        description: "true returns only sessions held as a BOF at this meeting, false only the others; " \
                     "omit for all. BOF here is how the session was scheduled at the meeting, " \
                     "not the group's current state"
      }
    },
    required: [ "meeting_number" ]
  )

  output_schema(
    type: "object",
    properties: {
      sessions: {
        type: "array",
        items: {
          type: "object",
          properties: {
            id: { type: "integer" },
            name: { type: "string" },
            group: { type: "string" },
            group_name: { type: "string" },
            purpose: { type: "string" },
            requested_duration: { type: "integer" },
            on_agenda: { type: "boolean" },
            bof: { type: "boolean" },
            attendees: { type: "integer" },
            remote_instructions: { type: "string" }
          },
          required: [ "id" ]
        }
      }
    },
    required: [ "sessions" ]
  )

  class << self
    def call(server_context:, **params)
      meeting = Meeting.find_by(number: params[:meeting_number])

      unless meeting
        return MCP::Tool::Response.new(
          [ { type: "text", text: "Meeting '#{params[:meeting_number]}' not found" } ],
          error: true
        )
      end

      sessions = meeting.sessions.includes(:group)
      if params[:group_acronym]
        sessions = sessions.joins(:group).where(groups: { acronym: params[:group_acronym] })
      end
      sessions = sessions.where(bof: params[:bof]) unless params[:bof].nil?

      data = { sessions: sessions.map { |s| session_to_hash(s) } }

      MCP::Tool::Response.new(
        [ { type: "text", text: JSON.generate(data) } ],
        structured_content: data
      )
    end

    private

    def session_to_hash(session)
      {
        id: session.datatracker_id,
        name: session.name,
        group: session.group&.acronym,
        group_name: session.group&.name,
        purpose: session.purpose,
        requested_duration: session.requested_duration,
        on_agenda: session.on_agenda,
        bof: session.bof,
        attendees: session.attendees,
        remote_instructions: session.remote_instructions
      }
    end
  end
end
