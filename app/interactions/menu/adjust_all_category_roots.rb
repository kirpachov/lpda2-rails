# frozen_string_literal: true

module Menu
  # One-time run to fix production category roots.
  # Returns the ids of the categories that had a wrong root_id.
  class AdjustAllCategoryRoots < ActiveInteraction::Base

    boolean :dry_run, default: true

    def execute
      @fixed_ids = []

      Menu::Category.transaction do
        Menu::Category.find_each do |category|
          category.assign_root
          next unless category.root_id_changed?

          @fixed_ids << category.id
          category.save! unless dry_run
        end

        raise ActiveRecord::Rollback if dry_run
      end

      print_dry_run if dry_run

      @fixed_ids
    end

    private

    def print_dry_run
      msg = <<~MSG
        Running in dry run mode. Please provide dry_run: false to actually apply changes.

        Categories with wrong root_id (#{@fixed_ids.count}).
        Some of them: #{@fixed_ids.first(10).join(", ")}
      MSG

      puts msg
      Rails.logger.warn msg
    end
  end
end
