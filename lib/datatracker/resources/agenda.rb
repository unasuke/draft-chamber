# frozen_string_literal: true

module Datatracker
  module Resources
    # Agenda data used by the datatracker agenda page. It is not part of the
    # /api/v1/ API, but it is the only source of whether a session was held
    # as a BOF at that meeting (isBoF).
    class Agenda < Base
      def find_by_meeting_number(number)
        response = client.get("#{endpoint}#{number}/agenda-data")
        handle_response(response).data
      end

      private

      def endpoint
        "/api/meeting/"
      end
    end
  end
end
