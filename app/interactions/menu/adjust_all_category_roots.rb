# frozen_string_literal: true

module Menu
  # One-time run to fix production category roots.
  class AdjustAllCategoryRoots < ActiveInteraction::Base
    def execute
      Menu::Category.visible.order("random()").find_each do |category|
        category.assign_root
        category.save!
      end
    end
  end
end
