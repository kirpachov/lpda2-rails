# frozen_string_literal: true

# Mark as deleted duplicated tags, ingredients and allergens that are not used by any dish.
# See CleanupDatabase::DeleteDuplicatedMenuItems docs.
class DeleteDuplicatedMenuItemsJob
  include Sidekiq::Worker
  sidekiq_options retry: 0, queue: "default"

  def perform
    CleanupDatabase::DeleteDuplicatedMenuItems.run!(dry_run: false)
  end
end
