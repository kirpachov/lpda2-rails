# frozen_string_literal: true

module CleanupDatabase
  # Will mark as "deleted" all the tags, ingredients and allergens that are both duplicated and not used by any dish.
  #
  # - Duplicated: same type and same name in every language, ignoring case and extra spaces.
  #   Description, color and image are not compared. Records without any name are never considered duplicated.
  # - Not used: not associated to any dish, or only associated to deleted dishes.
  #
  # Items used by a dish are never touched. When no item of a group of duplicates is used, the oldest one is kept.
  #
  # Usage from rails console:
  #   CleanupDatabase::DeleteDuplicatedMenuItems.run!(dry_run: true) # put dry_run: false to actually make changes
  class DeleteDuplicatedMenuItems < ActiveInteraction::Base
    # { model => [join model, foreign key] }
    MODELS = {
      Menu::Tag => [Menu::TagsInDish, :menu_tag_id],
      Menu::Ingredient => [Menu::IngredientsInDish, :menu_ingredient_id],
      Menu::Allergen => [Menu::AllergensInDish, :menu_allergen_id]
    }.freeze

    # Newer items are left alone: someone may have just created them and be about to add them to a dish.
    time :older_than, default: -> { 1.day.ago }

    boolean :dry_run, default: true

    # @return [Hash] ids of the (to be) deleted records for each model name.
    def execute
      ids = MODELS.keys.index_with { |model| ids_to_delete(model) }

      if dry_run
        print_dry_run(ids)
      else
        ids = ids.to_h { |model, model_ids| [model, mark_as_deleted(model, model_ids)] }
        Rails.logger.info "#{self.class.name}: marked as deleted #{ids.transform_values(&:count)}"
      end

      ids.transform_keys(&:name)
    end

    private

    def ids_to_delete(model)
      model.visible.where(id: unused_duplicated_ids(model)).where("created_at < ?", older_than).order(:id).ids
    end

    def unused_duplicated_ids(model)
      used = used_ids(model)

      names_by_id(model).group_by(&:last).values.flat_map do |group|
        ids = group.map(&:first).sort
        unused = ids.reject { |id| used.include?(id) }

        # Always leave at least one item for each group.
        unused.size == ids.size ? unused.drop(1) : unused
      end
    end

    # @return [Hash] { id => { locale => normalized name } }
    def names_by_id(model)
      Mobility::Backends::ActiveRecord::KeyValue::TextTranslation
        .where(translatable_type: model.name, translatable_id: model.visible.select(:id), key: "name")
        .pluck(:translatable_id, :locale, :value)
        .each_with_object({}) do |(id, locale, value), names|
          name = value.to_s.squish.downcase
          (names[id] ||= {})[locale] = name if name.present?
        end
    end

    def used_ids(model)
      join_model, foreign_key = MODELS.fetch(model)

      join_model.where(menu_dish_id: Menu::Dish.visible.select(:id)).distinct.pluck(foreign_key).to_set
    end

    # Records are updated one by one so that each change is tracked, see TrackModelChanges.
    def mark_as_deleted(model, ids)
      model.where(id: ids).find_each.filter_map do |item|
        item.deleted!
        item.id
      rescue ActiveRecord::RecordInvalid => e
        Rails.logger.error("#{self.class.name}: cannot delete #{model.name} #{item.id}: #{e.message}")
        nil
      end
    end

    def print_dry_run(ids)
      msg = "Running in dry run mode. Please provide dry_run: false to actually mark records as deleted.\n"
      msg += ids.map { |model, model_ids| dry_run_message(model, model_ids) }.join

      puts msg # rubocop:disable Rails/Output
      Rails.logger.warn msg
    end

    def dry_run_message(model, ids)
      names = names_by_id(model)
      lines = ids.group_by { |id| names[id] }.map do |name, group|
        "  #{name.values.uniq.join(" / ")}: #{group.join(", ")}\n"
      end

      "\n#{model.model_name.human.pluralize} to be marked as deleted (#{ids.count})\n#{lines.join}"
    end
  end
end
