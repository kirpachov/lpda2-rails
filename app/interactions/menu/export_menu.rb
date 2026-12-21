# frozen_string_literal: true

module Menu
  # Export menu in xlsx format. Returns the content of the file.
  class ExportMenu < ActiveInteraction::Base
    TEXT_HEADERS = %w[name.it name.en description.it description.en status].freeze

    IMAGE_INCLUDES = { image: { attached_image_attachment: :blob } }.freeze
    IMAGES_INCLUDES = { images: { attached_image_attachment: :blob } }.freeze

    def execute
      XlsxFile.generate do |xlsx|
        xlsx.add_sheet("All") { |sheet| write_all(sheet) }
        xlsx.add_sheet("Allergens") { |sheet| write_allergens(sheet) }
        xlsx.add_sheet("Dishes") { |sheet| write_dishes(sheet) }
        xlsx.add_sheet("Ingredients") { |sheet| write_ingredients(sheet) }
        xlsx.add_sheet("Menu") { |sheet| write_menu(sheet) }
        xlsx.add_sheet("Tags") { |sheet| write_tags(sheet) }
      end
    end

    private

    # Each category is followed by its dishes, and each dish by its tags, allergens and ingredients.
    def write_all(sheet)
      sheet << ["element_type", "element_id", *TEXT_HEADERS, "images"]

      Menu::Category.visible.includes(categories_includes).each do |category|
        sheet << ["Category", category.id, *texts(category), *images_url(category)]

        category.visible_menu_dishes.each { |dish| write_dish_with_details(sheet, dish) }
      end
    end

    def write_dish_with_details(sheet, dish)
      sheet << ["Dish", dish.id, *texts(dish), *images_url(dish)]

      {
        "Tag" => dish.visible_menu_tags,
        "Allergen" => dish.visible_menu_allergens,
        "Ingredient" => dish.visible_menu_ingredients
      }.each do |type, records|
        records.each { |record| sheet << [type, record.id, *texts(record), image_url(record.image)] }
      end
    end

    def write_menu(sheet)
      write_priced_records(sheet, Menu::Category.visible.without_parent)
    end

    def write_dishes(sheet)
      write_priced_records(sheet, Menu::Dish.visible)
    end

    def write_priced_records(sheet, records)
      sheet << ["id", *TEXT_HEADERS, "price", "updated_at", "created_at", "images"]

      records.includes(:text_translations, IMAGES_INCLUDES).limit(1000).each do |record|
        sheet << [record.id, *texts(record), record.price, *timestamps(record), *images_url(record)]
      end
    end

    def write_allergens(sheet)
      sheet << ["id", *TEXT_HEADERS, "imageUrl", "updated_at", "created_at"]

      Menu::Allergen.visible.includes(details_includes).limit(1000).each do |allergen|
        sheet << [allergen.id, *texts(allergen), image_url(allergen.image), *timestamps(allergen)]
      end
    end

    def write_ingredients(sheet)
      sheet << ["id", *TEXT_HEADERS, "imageUrl", "updated_at", "created_at"]

      Menu::Ingredient.visible.includes(details_includes).limit(1000).each do |ingredient|
        sheet << [ingredient.id, *texts(ingredient), image_url(ingredient.image), *timestamps(ingredient)]
      end
    end

    def write_tags(sheet)
      sheet << ["id", *TEXT_HEADERS, "color", "imageUrl", "updated_at", "created_at"]

      Menu::Tag.visible.includes(details_includes).limit(1000).each do |tag|
        sheet << [tag.id, *texts(tag), tag.color, image_url(tag.image), *timestamps(tag)]
      end
    end

    # Values for the TEXT_HEADERS columns.
    # Memoized since the same dish, tag, allergen or ingredient is usually written many times.
    def texts(record)
      @texts ||= {}
      @texts[[record.class, record.id]] ||= [
        record.name_it, record.name_en, record.description_it, record.description_en, record.status
      ]
    end

    def timestamps(record)
      [record.updated_at, record.created_at].map { |time| time.strftime("%Y-%m-%d %H:%M") }
    end

    def images_url(record)
      record.images.map { |image| image_url(image) }
    end

    # Memoized since generating a signed URL is slow, and the same images are written in many rows.
    def image_url(image)
      return if image.nil?

      @image_urls ||= {}
      @image_urls.fetch(image.id) { @image_urls[image.id] = image.url }
    end

    def details_includes
      [:text_translations, IMAGE_INCLUDES]
    end

    def dishes_includes
      [
        :text_translations,
        IMAGES_INCLUDES,
        {
          visible_menu_tags: details_includes,
          visible_menu_allergens: details_includes,
          visible_menu_ingredients: details_includes
        }
      ]
    end

    def categories_includes
      [:text_translations, IMAGES_INCLUDES, { visible_menu_dishes: dishes_includes }]
    end
  end
end
