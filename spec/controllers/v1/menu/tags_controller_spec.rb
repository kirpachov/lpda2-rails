# frozen_string_literal: true

require "rails_helper"

MENU_TAG_ITEM_STRUCTURE = "MENU_TAG_ITEM_STRUCTURE"
RSpec.shared_context MENU_TAG_ITEM_STRUCTURE do |options = {}|
  it "includes all basic information" do
    expect(subject).to include(
      id: Integer,
      created_at: String,
      updated_at: String
    )
  end

  if options[:has_name] == true
    it "has name" do
      expect(subject).to include(
        name: String
      )
    end
  elsif options[:has_name] == false
    it "does not have name" do
      expect(subject).to include(
        name: nil
      )
    end
  end

  if options[:has_description] == true
    it "has description" do
      expect(subject).to include(
        description: String
      )
    end
  elsif options[:has_description] == false
    it "does not have description" do
      expect(subject).to include(
        description: nil
      )
    end
  end

  if options[:has_image] == true
    it "has image" do
      expect(subject[:image]).to be_a(Hash)
      # TODO: may validate image content
    end
  elsif options[:has_image] == false
    it "does not have image" do
      expect(subject).to include(image: nil)
    end
  end

  if options[:has_color] == true
    it "has color" do
      expect(subject).to include(color: String)
    end
  elsif options[:has_color] == false
    it "does not have color" do
      expect(subject).to include(color: nil)
    end
  end
end

RSpec.describe V1::Menu::TagsController, type: :controller do
  include_context CONTROLLER_UTILS_CONTEXT
  include_context TESTS_OPTIMIZATIONS_CONTEXT

  let(:instance) { described_class.new }
  let(:user) { create(:user) }

  def create_menu_tags(count, attrs = {})
    items = count.times.map do |_i|
      build(:menu_tag, attrs)
    end

    Menu::Tag.import! items, validate: false
  end

  describe "#index" do
    it { expect(instance).to respond_to(:index) }
    it { expect(described_class).to route(:get, "/v1/menu/tags").to(action: :index, format: :json) }

    def req(params = {})
      get :index, params:
    end

    context "basic" do
      subject { response }

      before do
        req
      end

      it { is_expected.to have_http_status(:ok) }

      context "response" do
        subject { parsed_response_body }

        it do
          is_expected.to be_a(Hash)
          is_expected.to include(items: Array, metadata: Hash)
        end
      end
    end

    context "should return all tags, paginated" do
      before do
        create_menu_tags(10)
      end

      it do
        expect(Menu::Tag.count).to eq 10
        expect(Menu::Tag.all.pluck(:status)).to all(eq "active")
      end

      context "without pagination params" do
        subject { parsed_response_body }

        before do
          create_menu_tags(20)
          req
        end

        it do
          expect(Menu::Tag.count).to eq 30
          expect(Menu::Tag.all.pluck(:status)).to all(eq "active")
          expect(subject[:items].size).to eq 10
          expect(subject[:metadata][:total_count]).to eq 30
          expect(subject[:metadata][:current_page]).to eq 1
          expect(subject[:metadata][:per_page]).to eq 10
        end
      end

      context "page 1" do
        subject { parsed_response_body }

        before { req(page: 1, per_page: 3) }

        it do
          expect(subject[:items].size).to eq 3
          expect(subject[:metadata][:total_count]).to eq 10
          expect(subject[:metadata][:current_page]).to eq 1
          expect(subject[:metadata][:per_page]).to eq 3
        end
      end

      context "page 2" do
        subject { parsed_response_body }

        before { req(page: 2, per_page: 3) }

        it do
          expect(subject[:items].size).to eq 3
          expect(subject[:metadata][:total_count]).to eq 10
          expect(subject[:metadata][:current_page]).to eq 2
          expect(subject[:metadata][:per_page]).to eq 3
        end

        context "should equal to offset 1" do
          before do
            @page1 = parsed_response_body
            req(offset: 1, per_page: 3)
            @offset0 = parsed_response_body
          end

          it { expect(@page1).to eq @offset0 }
        end
      end

      context "page 4" do
        subject { parsed_response_body }

        before { req(page: 4, per_page: 3) }

        it do
          expect(subject[:items].size).to eq 1
          expect(subject[:metadata][:total_count]).to eq 10
          expect(subject[:metadata][:current_page]).to eq 4
          expect(subject[:metadata][:per_page]).to eq 3
        end
      end

      context "page 10" do
        subject { parsed_response_body }

        before { req(page: 10, per_page: 3) }

        it do
          expect(subject[:items].size).to eq 0
          expect(subject[:metadata][:total_count]).to eq 10
          expect(subject[:metadata][:current_page]).to eq 10
          expect(subject[:metadata][:per_page]).to eq 3
        end
      end

      context "when calling all pages to get all tags" do
        subject do
          req(page: 1, per_page: 5)
          @items = parsed_response_body[:items]
          req(page: 2, per_page: 5)
          @items += parsed_response_body[:items]
          req(page: 3, per_page: 5)
          @items += parsed_response_body[:items]
          @items
        end

        it do
          expect(subject.length).to eq 10
          expect(subject).to all(be_a(Hash))
          expect(subject.pluck(:id).uniq.count).to eq 10
        end
      end
    end

    context "returned items should contain all relevant information" do
      subject { parsed_response_body[:items].first }

      let!(:image) { create(:image, :with_attached_image) }

      let!(:tag) do
        create(:menu_tag, name: nil, description: nil).tap do |cat|
          cat.image = image
        end
      end

      before { req }

      context "checking test data" do
        it do
          expect(Menu::Tag.count).to eq 1
          expect(subject).to be_a(Hash)
          expect(Menu::Tag.find(subject[:id])).to be_a(Menu::Tag)
          expect(tag.image).not_to be_nil
        end
      end

      it_behaves_like MENU_TAG_ITEM_STRUCTURE, has_name: false, has_description: false, has_image: true
    end

    context "when filtering by query" do
      before do
        5.times.each do |i|
          create(:menu_tag, name: "Tag ##{i + 1}!!!", description: "Description for ##{i + 1}!!!")
        end
      end

      context "checking test data" do
        it do
          expect(Menu::Tag.count).to eq 5
          expect(Menu::Tag.all).to all(be_valid)
          expect(Menu::Tag.all.map(&:name)).to all(be_present)
          expect(Menu::Tag.all.map(&:name)).to all(be_a String)
          expect(Menu::Tag.all.map(&:description)).to all(be_present)
          expect(Menu::Tag.all.map(&:description)).to all(be_a String)
        end
      end

      context "when querying with {query: ''} should return all items" do
        subject do
          req(query: "")
          parsed_response_body[:items]
        end

        it do
          expect(subject.count).to eq 5
          expect(subject.pluck(:id).uniq.count).to eq 5
        end
      end

      context "when querying with {query: nil} should return all items" do
        subject do
          req(query: nil)
          parsed_response_body[:items]
        end

        it do
          expect(subject.count).to eq 5
          expect(subject.pluck(:id).uniq.count).to eq 5
        end
      end

      context "when querying with {query: 'Tag #1'} should return just the first item" do
        subject do
          req(query: "Tag #1")
          parsed_response_body[:items]
        end

        it do
          expect(subject.count).to eq 1
          expect(subject.pluck(:id).uniq.count).to eq 1
          expect(subject.first[:name]).to eq "Tag #1!!!"
        end
      end

      context "when querying with {query: 'Description for #1'} should return just the first item" do
        subject do
          req(query: "Description for #1")
          parsed_response_body[:items]
        end

        it do
          expect(subject.count).to eq 1
          expect(subject.pluck(:id).uniq.count).to eq 1
          expect(subject.first[:name]).to eq "Tag #1!!!"
          expect(subject.first[:description]).to eq "Description for #1!!!"
        end
      end

      context "when querying with {query: 'Description for #5'} should return just the first item" do
        subject do
          req(query: "Description for #5")
          parsed_response_body[:items]
        end

        it do
          expect(subject.count).to eq 1
          expect(subject.pluck(:id).uniq.count).to eq 1
          expect(subject.first[:name]).to eq "Tag #5!!!"
          expect(subject.first[:description]).to eq "Description for #5!!!"
        end
      end
    end

    context "should return only non-deleted items" do
      subject do
        req
        parsed_response_body[:items]
      end

      before do
        create(:menu_tag, status: :active)
        create(:menu_tag, status: :deleted)
      end

      it do
        expect(Menu::Tag.count).to eq 2
        expect(Menu::Tag.visible.count).to eq 1
        expect(subject).to all(include(status: "active"))
        expect(subject.size).to eq 1
      end
    end

    context "when providing {avoid_associated_dish_id: <DishId>}" do
      let(:dish) { create(:menu_dish) }

      before do
        create_list(:menu_tag, 3)
        dish.tags = [Menu::Tag.all.sample]
        req(avoid_associated_dish_id: dish.id)
        create(:menu_dish).tags = Menu::Tag.all
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(parsed_response_body).not_to include(message: String)
        expect(parsed_response_body[:items].count).to eq 2
      end
    end

    context "when providing {associated_dish_id: <DishId>}" do
      let(:dish) { create(:menu_dish) }

      before do
        create_list(:menu_tag, 3)
        dish.tags = [Menu::Tag.all.sample]
        req(associated_dish_id: dish.id)
        create(:menu_dish).tags = Menu::Tag.all
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(parsed_response_body).not_to include(message: String)
        expect(parsed_response_body[:items].count).to eq 1
        expect(parsed_response_body.dig(:items, 0, :id)).to eq dish.tags.first.id
      end
    end
  end

  describe "#show" do
    def req(params = {})
      get :show, params:
    end

    let(:tag) { create(:menu_tag) }

    it { expect(instance).to respond_to(:show) }
    it { expect(described_class).to route(:get, "/v1/menu/tags/2").to(action: :show, format: :json, id: 2) }

    context "basic" do
      subject do
        req(id: tag.id)
        parsed_response_body[:item]
      end

      let(:tag) { create(:menu_tag, name: nil, description: nil) }

      it do
        expect(tag).to be_valid
        expect(response).to be_successful
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_TAG_ITEM_STRUCTURE, has_name: false, has_description: false, has_image: false
    end

    context "when passing a invalid id" do
      subject { response }

      before { req(id: "invalid") }

      it_behaves_like NOT_FOUND
    end

    context "when passing a invalid id" do
      subject { response }

      before { req(id: 999_999) }

      it_behaves_like NOT_FOUND
    end

    context "when tag has image" do
      subject do
        req(id: tag.id)
        parsed_response_body[:item]
      end

      let(:tag) { create(:menu_tag, name: nil, description: nil) }

      before { tag.image = create(:image, :with_attached_image) }

      it do
        expect(tag).to be_valid
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_TAG_ITEM_STRUCTURE, has_name: false, has_description: false, has_image: true
    end

    context "when tag has name" do
      subject { parsed_response_body[:item] }

      let(:tag) { create(:menu_tag, description: nil, name: nil) }

      before do
        tag.update!(name: "test")
        tag.reload
        req(id: tag.id)
      end

      it do
        expect(tag.name).to eq "test"
        expect(tag).to be_valid
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_TAG_ITEM_STRUCTURE, has_name: true, has_description: false, has_image: false
      it { is_expected.to include(name: "test") }
    end

    context "when tag has description (in another language)" do
      subject { parsed_response_body[:item] }

      before do
        @initial_lang = I18n.locale
        I18n.locale = (I18n.available_locales - [I18n.default_locale]).sample
        tag.update!(description: "test-#{I18n.locale}")
        tag.reload
        req(id: tag.id, lang: I18n.locale)
      end

      after do
        I18n.locale = @initial_lang
        @initial_lang = nil
      end

      it do
        expect(tag.description).to eq "test-#{I18n.locale}"
        expect(tag).to be_valid
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_TAG_ITEM_STRUCTURE, has_name: true, has_description: true
      it { is_expected.to include(description: "test-#{I18n.locale}") }
    end
  end
end
