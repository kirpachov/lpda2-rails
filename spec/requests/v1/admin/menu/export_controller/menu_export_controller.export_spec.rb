# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GET /v1/admin/menu/export" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  def ingredients
    @ingredients ||= create_list(:menu_ingredient, 5)
  end

  def tags
    @tags ||= create_list(:menu_tag, 5)
  end

  def allergens
    @allergens ||= create_list(:menu_allergen, 5)
  end

  def populate_database
    2.times do
      create(:menu_category).tap do |category|
        category.assign_translation(:name, { it: "it: #{Faker::Lorem.word}", en: "en: #{Faker::Lorem.word}" })
        category.save!

        Random.rand(1..5).times do
          category.dishes << create(:menu_dish).tap do |dish|
            dish.assign_translation(:name, { it: "it: #{Faker::Lorem.word}", en: "en: #{Faker::Lorem.word}" })
            dish.save!

            ingredients.sample(rand(0..3)).each { |ing| dish.ingredients << ing }
            tags.sample(rand(1..3)).each { |tag| dish.tags << tag }
            allergens.sample(rand(0..3)).each { |allergen| dish.allergens << allergen }
          end
        end
      end
    end

    create(:menu_category, status: :deleted)
    create(:menu_dish, status: :deleted)
    create(:menu_allergen, status: :deleted)
    create(:menu_tag, status: :deleted)
    create(:menu_ingredient, status: :deleted)
  end

  let(:file) do
    fname = "/tmp/FOR_TEST_PURPOSES#{SecureRandom.hex}Reservations.xlsx"
    File.write(fname, response.body, mode: "wb")
    Roo::Excelx.new(fname)
  end
  let(:default_headers) { auth_headers }
  let(:default_params) { {} }

  def col_index(sheet_name, col_name)
    file.sheet(sheet_name).row(1).index(col_name) + 1
  end

  def col_values(sheet_name)
    file.sheet(sheet_name).column(col_index(col_name))[1..]
  end

  def req(params: default_params, headers: default_headers)
    get "/v1/admin/menu/export", headers:, params:
  end

  context "when not authenticated" do
    let(:default_headers) { {} }

    before { req }

    it do
      expect(response).to have_http_status(:unauthorized)
      expect(json).to include(message: String)
    end
  end

  context "when making basic request" do
    before do
      populate_database
      req
    end

    it do
      expect(Menu::Category.deleted.count).to be_positive
      expect(Menu::Ingredient.deleted.count).to be_positive
      expect(Menu::Dish.deleted.count).to be_positive
      expect(Menu::Allergen.deleted.count).to be_positive
      expect(Menu::Tag.deleted.count).to be_positive
      expect(Menu::Category.count).to be_positive
      expect(Menu::Ingredient.count).to be_positive
      expect(Menu::Dish.count).to be_positive
      expect(Menu::Tag.count).to be_positive
      expect(Menu::TagsInDish.count).to be_positive
      expect(Menu::DishesInCategory.count).to be_positive
      expect(Menu::Allergen.count).to be_positive
      expect(response).to have_http_status(:ok)
    end

    it "exports a xlsx file with all the sheets" do
      expect(response.headers["Content-Type"]).to eq "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      expect(file.sheets).to match_array(%w[All Allergens Dishes Ingredients Menu Tags])
    end

    it "Allergens, Ingredients, Tags and Menu sheets should have all the columns" do
      columns = %w[id name.it name.en description.it description.en status created_at updated_at]

      %w[Allergens Ingredients Tags Menu].each do |sheet|
        expect(file.sheet(sheet).row(1)).to include(*columns)
      end
    end

    it "each sheet should list all the non-deleted records" do
      {
        "Allergens" => Menu::Allergen.where.not(status: :deleted),
        "Ingredients" => Menu::Ingredient.where.not(status: :deleted),
        "Tags" => Menu::Tag.where.not(status: :deleted),
        "Menu" => Menu::Category.where.not(status: :deleted).without_parent
      }.each do |sheet, records|
        expect(file.sheet(sheet).column(col_index(sheet, "id"))).to contain_exactly("id", *records.map(&:id))
      end
    end

    it "checking created_at and updated_at of each sheet" do
      {
        "Dishes" => Menu::Dish.where.not(status: :deleted),
        "Allergens" => Menu::Allergen.where.not(status: :deleted),
        "Tags" => Menu::Tag.where.not(status: :deleted),
        "Menu" => Menu::Category.where.not(status: :deleted).where(parent_id: nil)
      }.each do |sheet, records|
        %w[created_at updated_at].each do |col|
          expect(file.sheet(sheet).column(col_index(sheet, col)))
            .to contain_exactly(col, *records.map { |t| t.send(col).strftime("%Y-%m-%d %H:%M") })
        end
      end
    end

    it "All sheet should list every category, dish, tag, allergen and ingredient without skipping any" do
      expected = Menu::Category.visible.flat_map do |category|
        [["Category", category.id]] + category.visible_menu_dishes.flat_map do |dish|
          [["Dish", dish.id]] +
            dish.visible_menu_tags.map { |tag| ["Tag", tag.id] } +
            dish.visible_menu_allergens.map { |allergen| ["Allergen", allergen.id] } +
            dish.visible_menu_ingredients.map { |ingredient| ["Ingredient", ingredient.id] }
        end
      end

      sheet = file.sheet("All")
      rows = (2..sheet.last_row).map { |index| sheet.row(index).first(2) }
      expect(rows).to match_array(expected)
    end

    context "when a dish has many images" do
      let(:dish) { create(:menu_dish) }
      let(:images) { create_list(:image, 2, :with_attached_image) }

      before do
        images.each { |image| dish.images << image }
        req
      end

      it "exports the url of each image" do
        row = file.sheet("Dishes").each_row_streaming.map { |cells| cells.map(&:value) }.find { |cells| cells[0] == dish.id }

        expect(row.last(2)).to eq images.map(&:url)
      end
    end

    context "when checking dishes" do
      it do
        expect(file.sheet("Dishes").column(col_index("Dishes", "id")))
          .to contain_exactly("id", *Menu::Dish.where.not(status: :deleted).map(&:id))

        expect(Menu::Dish.visible.count).to be_positive
        row = file.sheet("Dishes").row(2)
        expect(row[col_index("Dishes", "id") - 1]).to be_present
        record = Menu::Dish.find(row[col_index("Dishes", "id") - 1])
        expect(record.name_it).to eq row[col_index("Dishes", "name.it") - 1]
        expect(record.name_en).to eq row[col_index("Dishes", "name.en") - 1]
        expect(record.description_it).to eq row[col_index("Dishes", "description.it") - 1]
        expect(record.description_en).to eq row[col_index("Dishes", "description.en") - 1]
        expect(record.status).to eq row[col_index("Dishes", "status") - 1]
      end
    end
  end
end
