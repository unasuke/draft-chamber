# frozen_string_literal: true

module DatatrackerImport
  class SessionImporter < BaseImporter
    def import(meeting_number:)
      log("Importing sessions for meeting #{meeting_number}...")

      objects = fetch_all_pages(
        client.sessions,
        meeting__number: meeting_number
      )
      log("Fetched #{objects.size} sessions from API")

      import_missing_groups(objects)
      bof_session_ids = fetch_bof_session_ids(meeting_number)

      objects.each do |obj|
        meeting = UriResolver.resolve_optional(obj["meeting"], Meeting)
        group = UriResolver.resolve_optional(obj["group"], Group)

        unless meeting
          log("Meeting not found for URI: #{obj["meeting"]}, skipping")
          @stats[:errors] += 1
          next
        end

        attributes = {
          meeting: meeting,
          group: group,
          name: obj["name"],
          purpose: extract_name_from_uri(obj["purpose"]),
          requested_duration: obj["requested_duration"],
          on_agenda: obj["on_agenda"],
          remote_instructions: obj["remote_instructions"],
          attendees: obj["attendees"],
          datatracker_id: obj["id"]
        }
        # Sessions not on the agenda (e.g. unscheduled BOF requests) are not BOFs
        attributes[:bof] = bof_session_ids.include?(obj["id"]) if bof_session_ids

        upsert_record(Session, resource_uri: obj["resource_uri"], attributes: attributes)
      end

      log("Sessions import complete: #{stats}")
      stats
    end

    private

    # Imports groups referenced by sessions but not yet in the database
    # (BOFs, research groups, areas, ...). On failure the sessions are
    # imported without a group and the next sync retries.
    def import_missing_groups(objects)
      uris = objects.filter_map { |obj| obj["group"].presence }.uniq
      missing = uris - Group.where(resource_uri: uris).pluck(:resource_uri)
      return if missing.empty?

      GroupImporter.new(client: client).import_by_uris(missing)
    rescue Datatracker::NotFoundError, Datatracker::BadRequestError, Datatracker::ServerError => e
      log("Failed to import missing groups, continuing without them: #{e.message}", level: :warn)
    end

    # Returns the datatracker IDs of sessions held as BOFs at the meeting, or
    # nil when it cannot be determined, in which case bof is left unchanged.
    # BOFs are only held at IETF meetings, so interims are skipped.
    def fetch_bof_session_ids(meeting_number)
      return nil unless Meeting.find_by(number: meeting_number)&.ietf?

      schedule = client.agenda.find_by_meeting_number(meeting_number)["schedule"]
      unless schedule.is_a?(Array) && schedule.any? { |item| item.is_a?(Hash) && item.key?("isBoF") }
        log("agenda-data for meeting #{meeting_number} has no isBoF, leaving bof unchanged", level: :warn)
        return nil
      end

      schedule.filter_map { |item| item["sessionId"] if item.is_a?(Hash) && item["isBoF"] == true }.to_set
    rescue Datatracker::NotFoundError, Datatracker::BadRequestError, Datatracker::ServerError => e
      log("Failed to fetch agenda-data for meeting #{meeting_number}, leaving bof unchanged: #{e.message}", level: :warn)
      nil
    end
  end
end
