# frozen_string_literal: true

# Merge tags, ingredients and allergens that are completely identical.
# Not scheduled: may take long. Safe to interrupt and run again.
# See CleanupDatabase::MergeIdenticalMenuItems docs.
#
# Usage from rails console:
#   MergeIdenticalMenuItemsJob.perform_async
class MergeIdenticalMenuItemsJob
  include Sidekiq::Worker
  sidekiq_options retry: 0, queue: "default"

  def perform
    CleanupDatabase::MergeIdenticalMenuItems.run!(dry_run: false)
  end
end
