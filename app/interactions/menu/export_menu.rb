# frozen_string_literal: true

module Menu
  # Export menu in xlsx format. Returns the content of the file.
  #
  # Reads plain values with `pluck` instead of loading records with `includes`: a full menu is made of tens of
  # thousands of records (dishes, translations, images, join tables...) and instantiating them all takes most of the
  # time. In development it's even worse, since Bullet keeps track of each one of them.
  class ExportMenu < ActiveInteraction::Base
    TEXT_HEADERS = %w[name.it name.en description.it description.en].freeze
    TEXTS = [%w[name it], %w[name en], %w[description it], %w[description en]].freeze

    def execute
      XlsxFile.generate do |xlsx|
        xlsx.add_sheet("All") { |sheet| write_all(sheet) }
        xlsx.add_sheet("Allergens") { |sheet| write_details(sheet, Menu::Allergen) }
        xlsx.add_sheet("Dishes") { |sheet| write_priced(sheet, Menu::Dish.visible) }
        xlsx.add_sheet("Ingredients") { |sheet| write_details(sheet, Menu::Ingredient) }
        xlsx.add_sheet("Menu") { |sheet| write_priced(sheet, Menu::Category.visible.without_parent) }
        xlsx.add_sheet("Tags") { |sheet| write_details(sheet, Menu::Tag, extra_columns: %w[color]) }
      end
    end

    private

    # Each category is followed by its dishes, and each dish by its tags, allergens and ingredients.
    def write_all(sheet)
      sheet << ["element_type", "element_id", *TEXT_HEADERS, "status", "images"]

      dishes = rows_with_details

      rows_by_id(Menu::Category).each do |category_id, category_row|
        sheet << category_row

        dish_ids_by_category.fetch(category_id, []).each do |dish_id|
          dishes.fetch(dish_id, []).each { |row| sheet << row }
        end
      end
    end

    # @return [Hash] dish id => rows of the dish itself, its tags, its allergens and its ingredients.
    def rows_with_details
      details = [
        [rows_by_id(Menu::Tag), ids_by_dish(Menu::TagsInDish, :menu_tag_id)],
        [rows_by_id(Menu::Allergen), ids_by_dish(Menu::AllergensInDish, :menu_allergen_id)],
        [rows_by_id(Menu::Ingredient), ids_by_dish(Menu::IngredientsInDish, :menu_ingredient_id)]
      ]

      rows_by_id(Menu::Dish).to_h do |dish_id, dish_row|
        # Deleted elements are missing from `rows`, so they are skipped.
        [dish_id, [dish_row] + details.flat_map { |rows, ids| rows.values_at(*ids[dish_id]).compact }]
      end
    end

    # @return [Hash] id => row for the "All" sheet, only for visible records.
    def rows_by_id(model)
      model.visible.order(:id).pluck(:id, :status).to_h do |id, status|
        [id, [model.name.demodulize, id, *texts(model, id), status, *image_urls(model, id)]]
      end
    end

    def write_priced(sheet, records)
      sheet << ["id", *TEXT_HEADERS, "status", "price", "updated_at", "created_at", "images"]

      records.order(:id).pluck(:id, :status, :price, :updated_at, :created_at).each do |id, status, price, *timestamps|
        sheet << [
          id, *texts(records.klass, id), status, price, *format_times(timestamps), *image_urls(records.klass, id)
        ]
      end
    end

    def write_details(sheet, model, extra_columns: [])
      sheet << ["id", *TEXT_HEADERS, "status", *extra_columns, "imageUrl", "updated_at", "created_at"]

      model.visible.order(:id).pluck(:id, :updated_at, :created_at, :status, *extra_columns).each do |row|
        id, updated_at, created_at, *values = row
        image_url = image_urls(model, id).first

        sheet << [id, *texts(model, id), *values, image_url, *format_times([updated_at, created_at])]
      end
    end

    def format_times(times)
      times.map { |time| time.strftime("%Y-%m-%d %H:%M") }
    end

    def dish_ids_by_category
      @dish_ids_by_category ||= group_pairs(
        Menu::DishesInCategory.order(:index, :id).pluck(:menu_category_id, :menu_dish_id)
      )
    end

    def ids_by_dish(join_model, column)
      group_pairs(join_model.order(:index, :id).pluck(:menu_dish_id, column))
    end

    # [[1, "a"], [1, "b"]] => { 1 => ["a", "b"] }
    def group_pairs(pairs)
      pairs.group_by(&:first).transform_values { |group| group.map(&:last) }
    end

    # Values for the TEXT_HEADERS columns.
    def texts(model, id)
      translations(model).fetch(id, {}).values_at(*TEXTS)
    end

    # @return [Hash] record id => { ["name", "it"] => "Pizza", ... }
    def translations(model)
      @translations ||= {}
      @translations[model] ||= load_translations(model)
    end

    def load_translations(model)
      result = Hash.new { |hash, id| hash[id] = {} }

      Mobility::Backends::ActiveRecord::KeyValue::TextTranslation
        .where(translatable_type: model.name, translatable_id: model.visible.select(:id))
        .pluck(:translatable_id, :key, :locale, :value)
        .each { |id, key, locale, value| result[id][[key, locale]] = value.presence }

      result
    end

    def image_urls(model, id)
      image_ids_by_record(model).fetch(id, []).map { |image_id| url_by_image_id[image_id] }
    end

    def image_ids_by_record(model)
      @image_ids_by_record ||= {}
      @image_ids_by_record[model] ||= group_pairs(
        image_to_records(model).order(:position, :id).pluck(:record_id, :image_id)
      )
    end

    def image_to_records(model)
      ImageToRecord.where(record_type: model.name, record_id: model.visible.select(:id))
    end

    # Same URLs as Image#url.
    def url_by_image_id
      @url_by_image_id ||= begin
        blob_id_by_image_id = ActiveStorage::Attachment
                              .where(record_type: "Image", name: "attached_image", record_id: exported_image_ids)
                              .pluck(:record_id, :blob_id).to_h
        blobs = ActiveStorage::Blob.where(id: blob_id_by_image_id.values)
        url_by_blob_id = blobs.to_h { |blob| [blob.id, blob_url(blob)] }

        blob_id_by_image_id.transform_values { |blob_id| url_by_blob_id[blob_id] }
      end
    end

    def exported_image_ids
      [Menu::Category, Menu::Dish, Menu::Tag, Menu::Allergen, Menu::Ingredient]
        .map { |model| image_to_records(model) }.reduce(:or).select(:image_id)
    end

    def blob_url(blob)
      Rails.application.routes.url_helpers.rails_blob_url(blob, host: Config.base_url)
    end
  end
end
