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

      objects.each do |obj|
        meeting = UriResolver.resolve_optional(obj["meeting"], Meeting)
        group = UriResolver.resolve_optional(obj["group"], Group)

        unless meeting
          log("Meeting not found for URI: #{obj["meeting"]}, skipping")
          @stats[:errors] += 1
          next
        end

        upsert_record(Session, resource_uri: obj["resource_uri"], attributes: {
          meeting: meeting,
          group: group,
          name: obj["name"],
          purpose: extract_name_from_uri(obj["purpose"]),
          requested_duration: obj["requested_duration"],
          on_agenda: obj["on_agenda"],
          remote_instructions: obj["remote_instructions"],
          attendees: obj["attendees"],
          datatracker_id: obj["id"]
        })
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
  end
end
