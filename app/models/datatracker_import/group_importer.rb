# frozen_string_literal: true

module DatatrackerImport
  class GroupImporter < BaseImporter
    # Number of group IDs per id__in request, keeping the URL short
    BATCH_SIZE = 50

    def import(params = {})
      log("Importing groups...")

      objects = fetch_all_pages(client.groups, params)
      log("Fetched #{objects.size} groups from API")

      import_objects(objects)

      log("Groups import complete: #{stats}")
      stats
    end

    # Imports the groups identified by the given resource URIs
    # (e.g. "/api/v1/group/group/2501/"), regardless of their type or state.
    def import_by_uris(uris)
      ids = uris.filter_map { |uri| uri.to_s[%r{/(\d+)/\z}, 1] }.uniq
      return stats if ids.empty?

      log("Importing #{ids.size} groups by URI...")

      objects = ids.each_slice(BATCH_SIZE).flat_map do |batch|
        fetch_all_pages(client.groups, id__in: batch.join(","))
      end
      log("Fetched #{objects.size} groups from API")

      import_objects(objects)

      log("Groups import by URI complete: #{stats}")
      stats
    end

    private

    def import_objects(objects)
      # Pass 1: Create/update all group records without parent
      objects.each { |obj| upsert_group(obj) }

      # Pass 2: Resolve parent references
      objects.each { |obj| resolve_parent(obj) }
    end

    def upsert_group(obj)
      upsert_record(Group, resource_uri: obj["resource_uri"], attributes: {
        acronym: obj["acronym"],
        name: obj["name"],
        group_type: extract_name_from_uri(obj["type"]),
        state: extract_name_from_uri(obj["state"]),
        description: obj["description"],
        list_email: obj["list_email"],
        list_archive: obj["list_archive"]
      })
    end

    def resolve_parent(obj)
      return if obj["parent"].blank?

      group = Group.find_by(resource_uri: obj["resource_uri"])
      parent = UriResolver.resolve_optional(obj["parent"], Group)
      if group && parent && group.parent_id != parent.id
        group.update!(parent: parent)
      end
    end
  end
end
