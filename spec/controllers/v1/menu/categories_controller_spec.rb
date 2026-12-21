# frozen_string_literal: true

require "rails_helper"

RSpec.describe V1::Menu::CategoriesController, type: :controller do
  include_context CONTROLLER_UTILS_CONTEXT
  include_context TESTS_OPTIMIZATIONS_CONTEXT

  let(:instance) { described_class.new }

  def create_menu_categories(count, attrs = {})
    create_list(:menu_category, count, attrs)
  end

  describe "#index" do
    it { expect(instance).to respond_to(:index) }
    it { expect(described_class).to route(:get, "/v1/menu/categories").to(action: :index, format: :json) }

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

    context "when inactive categories, should not be found" do
      before do
        create(:menu_category, status: :inactive)
        req
      end

      it do
        expect(Menu::Category.count).to eq 1
        expect(Menu::Category.all.pluck(:status)).to all(eq "inactive")
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "when inactive categories, should not be found even when its root is visible" do
      let(:root) { create(:menu_category) }

      before do
        create(:menu_category, status: :inactive, parent: root, visibility: nil)
        req
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to match_array(%w[active inactive])
        expect(response).to be_successful
        expect(json[:items].pluck(:id)).to eq [root.id]
      end
    end

    context "when inactive categories, should not be found even when by secret" do
      let(:root) { create(:menu_category) }

      before do
        cat = create(:menu_category, status: :inactive, parent: root, visibility: nil)
        req(ids: [cat.secret])
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to match_array(%w[active inactive])
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "when category hasnt any dish and providing { skip_categories_without_dishes: true }" do
      before do
        create(:menu_category, parent: create_menu_categories(2).first, visibility: nil)
        req(skip_categories_without_dishes: true)
      end

      it do
        expect(Menu::Dish.count).to eq 0
        expect(Menu::Category.count).to eq(3)
        expect(Menu::Category.active.count).to eq(3)
        expect(Menu::Visibility.count).to eq 2
        expect(Menu::Visibility.all.where(public_visible: true).count).to eq 2
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "filtering for { skip_empty_categories: true } and categories have only inactive dishes and empty categories, should be empty cuz children categories are empty as well." do
      before do
        create_menu_categories(3)
        Menu::Category.first.dishes = create_list(:menu_dish, 2, status: :deleted)
        Menu::Category.second.dishes = create_list(:menu_dish, 3, status: :inactive)
        granny = Menu::Category.last
        create_menu_categories(2, visibility: nil, parent: granny)

        # Recursive check:
        create_menu_categories(1, visibility: nil,
                                  parent: granny.children.sample).first.dishes = create_list(:menu_dish, 2,
                                                                                             status: :deleted)

        # Recursive check #2:
        create_menu_categories(1, visibility: nil,
                                  parent: granny.children.sample.children.sample).first.dishes = create_list(
                                    :menu_dish, 2, status: :inactive
                                  )

        req(skip_empty_categories: true)
      end

      it do
        expect(Menu::Category.count).to eq 7
        expect(Menu::Dish.count).to eq 9
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "filtering for { skip_empty_categories: true } and categories are actually empty (no dishes, no categories)" do
      before do
        create_menu_categories(3)
        req(skip_empty_categories: true)
      end

      it do
        expect(Menu::Category.count).to eq 3
        expect(Menu::Dish.count).to eq 0
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "filtering for { skip_empty_categories: true } and some categories have dishes, other have children categories" do
      before do
        categories = create_menu_categories(2)
        create_menu_categories(2, parent: categories.first, visibility: nil).each do |sub_category|
          sub_category.dishes = create_list(:menu_dish, 2)
        end

        categories.last.dishes = create_list(:menu_dish, 2)
        req(skip_empty_categories: true, root_only: true)
      end

      it do
        expect(Menu::Category.count).to eq 4
        expect(Menu::Dish.count).to eq 6
        expect(response).to be_successful
        expect(json[:items]).not_to be_empty
        expect(json[:items].pluck(:id)).to match_array(Menu::Category.root.pluck(:id))
      end
    end

    context "when the category is visible but has status deleted" do
      before do
        create_menu_categories(2)
        Menu::Category.all.map do |item|
          item.visibility.update!(public_visible: true, private_visible: true)
          item.update!(status: :deleted)
        end

        req(root: true)
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to all(eq "deleted")
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "when public visibility is disabled" do
      before do
        create_menu_categories(2)
        Menu::Category.all.map { |item| item.visibility.update!(public_visible: false, private_visible: true) }
        req(root: true)
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to all(eq "active")
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "when public visibility is disabled but private visibility is enabled, and providing category id" do
      before do
        create_menu_categories(2)
        Menu::Category.all.map { |item| item.visibility.update!(public_visible: false, private_visible: true) }
        req(
          %w[ids id secret secrets].sample => [
            Menu::Category.all.limit(1).pluck(:secret).join(",")
          ]
        )
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to all(eq "active")
        expect(response).to be_successful
        expect(json[:items].count).to eq(1)
        expect(json[:items].pluck(:secret).first).to be_in(Menu::Category.all.pluck(:secret))
      end
    end

    context "when looking for sub-categories of private-visible category" do
      let(:root_category) do
        create(:menu_category).tap do |c|
          c.visibility.update!(public_visible: [false, true].sample, private_visible: true)
        end
      end

      let!(:sub_category) do
        create(:menu_category, visibility: nil, parent: root_category)
      end

      let!(:sub_sub_category) do
        create(:menu_category, visibility: nil, parent: sub_category)
      end

      let(:req_params) { { parent_id: root_category.id } }

      before do
        req(req_params)
      end

      it do
        expect(Menu::Category.count).to eq 3
        expect(Menu::Category.all.pluck(:status)).to all(eq "active")
        expect(json[:items].pluck(:id)).to contain_exactly(sub_category.id)
      end

      context "when looking for sub-sub category" do
        let(:req_params) { { parent_id: sub_category.id } }

        it { expect(json[:items].pluck(:id)).to contain_exactly(sub_sub_category.id) }
      end
    end

    [
      [1.day.from_now, 1.week.from_now],
      [1.week.ago, 1.day.ago],
      [1.year.ago, 2.weeks.ago]
    ].each do |from, to|
      context "when public visibility is enabled but current time is out of absolute timezone (from: #{from.inspect}, to: #{to.inspect})" do
        before do
          create_menu_categories(2)
          Menu::Category.all.map do |item|
            item.visibility.update!(public_visible: true, public_from: from, public_to: to)
          end
          req(root: true)
        end

        it do
          expect(Menu::Category.count).to eq 2
          expect(Menu::Category.all.pluck(:status)).to all(eq "active")
          expect(response).to be_successful
          expect(json[:items]).to be_empty
        end
      end
    end

    context "when public visibility is enabled but current time is out of daily visible time" do
      before do
        create_menu_categories(2)
        Menu::Category.all.map do |item|
          item.visibility.update!(public_visible: true, daily_from: 1.hour.ago, daily_to: 5.minutes.ago)
        end
        req(root: true)
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to all(eq "active")
        expect(response).to be_successful
        expect(json[:items]).to be_empty
      end
    end

    context "should return all categories, paginated" do
      before do
        create_menu_categories(10)
      end

      it do
        expect(Menu::Category.count).to eq 10
        expect(Menu::Category.all.pluck(:status)).to all(eq "active")
      end

      context "without pagination params" do
        subject { parsed_response_body }

        before do
          create_menu_categories(20)
          req
        end

        it do
          expect(Menu::Category.count).to eq 30
          expect(Menu::Category.all.pluck(:status)).to all(eq "active")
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

      context "when calling all pages to get all categories" do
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

    context "returned items should be ordered by :index by default" do
      before { create_menu_categories(2) }

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to all(eq "active")
        expect(Menu::Category.all.pluck(:index).sort!).to eq [0, 1].sort!
      end

      context "simple case - no params" do
        subject { parsed_response_body[:items] }

        before { req }

        it do
          expect(subject).to be_a(Array)
          expect(subject.count).to eq 2
          expect(subject[0][:index]).to eq 0
          expect(subject[1][:index]).to eq 1
        end
      end

      context "by switching indexes" do
        # it { expect(Menu::Category.all.order(:index).pluck(:index)).to eq [1, 3, 4, 10] }

        subject { parsed_response_body[:items] }

        before do
          Menu::Category.all.map do |item|
            item.update!(index: item.index + 2)
          end

          @first = Menu::Category.create!(index: 1)
          @last = Menu::Category.create!(index: 10)
          Menu::Visibility.update_all(public_visible: true)
          req
        end

        it do
          expect(Menu::Category.count).to eq 4
          expect(subject).to be_a(Array)
          expect(subject.pluck(:id)).to eq Menu::Category.order(:index).pluck(:id)
        end
      end
    end

    context "can exclude items by id with ?except=<id>" do
      subject { parsed_response_body[:items] }

      before do
        create_menu_categories(2)
        @excluded = Menu::Category.first
        req(except: @excluded.id)
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.all.pluck(:status)).to all(eq "active")
        expect(subject.count).to eq 1
        expect(subject.pluck(:id).uniq.count).to eq 1
        expect(subject.first[:id]).to eq Menu::Category.last.id
      end
    end

    %w[root root_only without_parent].each do |param_name|
      ["true", "t", "1", true, 1].each do |param_value|
        context "when filtering by { #{param_name.inspect}: #{param_value.inspect} } should return only categories without parent" do
          subject { parsed_response_body[:items] }

          let!(:parent) { create(:menu_category) }
          let!(:children) { create_list(:menu_category, 2, parent:, visibility: nil) }

          before do
            req(param_name => param_value)
          end

          it do
            expect(Menu::Category.count).to eq 3
            expect(Menu::Category.where(parent_id: nil).count).to eq 1
            expect(Menu::Category.where.not(parent_id: nil).count).to eq 2
            expect(subject.count).to eq 1
            expect(subject.pluck(:id).uniq).to match_array(Menu::Category.without_parent.pluck(:id))
            expect(subject.pluck(:parent_id)).to all(be_nil)
          end
        end
      end
    end

    context "returned items should contain all relevant information" do
      subject { parsed_response_body[:items].first }

      let!(:images) { create_list(:image, 2, :with_attached_image) }

      let!(:category) do
        create(:menu_category).tap do |cat|
          cat.images << images
        end
      end

      before { req }

      context "checking test data" do
        it do
          expect(Menu::Category.count).to eq 1
          is_expected.to be_a(Hash)
          expect(Menu::Category.find(subject[:id])).to be_a(Menu::Category)
          expect(category.visibility).to be_present
          expect(category.images).not_to be_empty
          expect(category.images.count).to be_positive
        end
      end

      it_behaves_like MENU_CATEGORY_STRUCTURE
      it {
        expect(subject).to include(
          parent_id: NilClass,
          name: NilClass,
          description: NilClass
        )
      }

      it { expect(subject[:images].count).to eq 2 }
    end

    context "when filtering by parent_id" do
      before do
        @parent = create(:menu_category)
        create_list(:menu_category, 2, visibility: nil, parent: @parent)
        create_list(:menu_category, 2)
      end

      context "checking test data" do
        it do
          expect(Menu::Category.count).to eq 2 + 2 + 1
          expect(Menu::Category.where(parent_id: nil).count).to eq 2 + 1
          expect(Menu::Category.where.not(parent_id: nil).count).to eq 2
        end
      end

      context "<id>: after request" do
        before { req(parent_id: @parent.id) }

        context "response" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 2
            expect(subject.pluck(:id).uniq.count).to eq 2
          end

          it {
            expect(Menu::Category.where(id: subject.pluck(:id).uniq).pluck(:id)).to match_array(Menu::Category.where(parent: @parent).pluck(:id))
          }
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            expect(subject[:total_count]).to eq 2
            expect(subject[:current_page]).to eq 1
            expect(subject[:per_page]).to eq 10
            expect(subject[:params]).to be_a(Hash)
            expect(subject[:params]).to include("parent_id" => @parent.id)
          end
        end
      end

      context "nil: after request" do
        before { req(parent_id: nil) }

        context "response" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 3
            expect(subject.pluck(:id).uniq.count).to eq 3
          end

          it {
            expect(Menu::Category.where(id: subject.pluck(:id).uniq).pluck(:id)).to match_array(Menu::Category.where(parent_id: nil).pluck(:id))
          }
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            expect(subject[:total_count]).to eq 3
            expect(subject[:current_page]).to eq 1
            expect(subject[:per_page]).to eq 10
            expect(subject[:params]).to be_a(Hash)
            expect(subject[:params]).to include("parent_id" => "")
          end
        end
      end
    end

    context "when filtering by query" do
      before do
        # visibility = create(:menu_visibility)
        5.times.map do |i|
          create(:menu_category, name: "Category ##{i + 1}!!!", description: "Description for ##{i + 1}!!!")
        end

        # Menu::Category.import! items, validate: false
      end

      context "checking test data" do
        it do
          expect(Menu::Category.count).to eq 5
          expect(Menu::Category.all).to all(be_valid)
          expect(Menu::Category.all.map(&:name)).to all(be_present)
          expect(Menu::Category.all.map(&:name)).to all(be_a String)
          expect(Menu::Category.all.map(&:description)).to all(be_present)
          expect(Menu::Category.all.map(&:description)).to all(be_a String)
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

      context "when querying with {query: 'Category #1'} should return just the first item" do
        subject do
          req(query: "Category #1")
          parsed_response_body[:items]
        end

        it do
          expect(subject.count).to eq 1
          expect(subject.pluck(:id).uniq.count).to eq 1
          expect(subject.first[:name]).to eq "Category #1!!!"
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
          expect(subject.first[:name]).to eq "Category #1!!!"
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
          expect(subject.first[:name]).to eq "Category #5!!!"
          expect(subject.first[:description]).to eq "Description for #5!!!"
        end
      end
    end

    context "when filtering by {fixed_price: true}" do
      before do
        # visibility = create(:menu_visibility)
        5.times.map do |i|
          create(:menu_category, price: (i + 1) * 10)
        end

        create_list(:menu_category, 5, price: nil)

        # Menu::Category.import! items, validate: false
      end

      context "checking test data" do
        subject { Menu::Category.all }

        it do
          expect(subject.map(&:price).uniq).to contain_exactly(nil, 10, 20, 30, 40, 50)
          expect(subject.map(&:price?)).to match_array(([false] * 5) + ([true] * 5))
          expect(subject.count).to eq 10
        end
      end

      context "when querying with {fixed_price: true}" do
        before { req(fixed_price: true) }

        context "items" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 5
            expect(subject.pluck(:id).uniq.count).to eq 5
            expect(subject.pluck(:price).uniq).to all(be_positive)
            expect(subject.pluck(:price).uniq).to all(be_a(Numeric))
          end
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            is_expected.to be_a(Hash)
            is_expected.to include(params: { fixed_price: true })
          end
        end
      end
    end

    context "when filtering for {fixed_price: false}" do
      before do
        # visibility = create(:menu_visibility)
        5.times.map do |i|
          create(:menu_category, price: (i + 1) * 10)
        end

        create_list(:menu_category, 5, price: nil)

        # Menu::Category.import! items, validate: false
      end

      context "checking test data" do
        subject { Menu::Category.all }

        it do
          expect(subject.map(&:price).uniq).to contain_exactly(nil, 10, 20, 30, 40, 50)
          expect(subject.map(&:price?)).to match_array(([false] * 5) + ([true] * 5))
          expect(subject.count).to eq 10
        end
      end

      context "when querying with {fixed_price: false}" do
        before { req(fixed_price: false) }

        context "items" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 5
            expect(subject.pluck(:id).uniq.count).to eq 5
            expect(subject.pluck(:price).uniq).to eq [nil]
          end
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            is_expected.to be_a(Hash)
            is_expected.to include(params: { fixed_price: false })
          end
        end
      end
    end

    %i[id ids].each do |id_param_name|
      context "when querying for {#{id_param_name}: <integer>}" do
        let(:categories) { create_menu_categories(5) }

        before do
          req(id_param_name => categories[0].id)
        end

        context "items" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 1
            expect(subject.pluck(:id)).to contain_exactly(categories[0].id)
          end
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            is_expected.to be_a(Hash)
            is_expected.to include(params: { id_param_name.to_s => categories[0].id })
          end
        end
      end

      context "when querying for {#{id_param_name}: <comma-separated-ids>}" do
        let(:categories) { create_menu_categories(5) }
        let(:ids) { [categories[0].id, categories[1].secret] }

        before do
          req(id_param_name => ids.join(","))
        end

        context "items" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 2
            expect(subject.pluck(:id)).to match_array(categories[0..1].map(&:id))
          end
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            is_expected.to be_a(Hash)
            is_expected.to include(params: { id_param_name.to_s => ids.join(",") })
          end
        end
      end

      context "when querying for {#{id_param_name}: <one-secret>}" do
        let(:categories) { create_menu_categories(5) }

        before do
          req(id_param_name => categories[0].secret)
        end

        context "items" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 1
            expect(subject.pluck(:id)).to match_array(categories[0].id)
          end
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            is_expected.to be_a(Hash)
            is_expected.to include(params: { id_param_name.to_s => categories[0].secret })
          end
        end
      end

      context "when querying for {#{id_param_name}: <comma-separated-secrets>}" do
        let(:categories) { create_menu_categories(5) }

        before do
          req(id_param_name => categories[0..1].map(&:secret).join(","))
        end

        context "items" do
          subject { parsed_response_body[:items] }

          it do
            expect(subject.count).to eq 2
            expect(subject.pluck(:id)).to match_array(categories[0..1].map(&:id))
          end
        end

        context "metadata" do
          subject { parsed_response_body[:metadata] }

          it do
            expect(subject).to be_a(Hash)
            is_expected.to include(params: { id_param_name.to_s => categories[0..1].map(&:secret).join(",") })
          end
        end
      end
    end

    context "should return only non-deleted items" do
      subject do
        req
        parsed_response_body[:items]
      end

      before do
        create(:menu_category, status: :active)
        create(:menu_category, status: :deleted)
      end

      it do
        expect(Menu::Category.count).to eq 2
        expect(Menu::Category.visible.count).to eq 1
        expect(subject).to all(include(status: "active"))
        expect(subject.size).to eq 1
      end
    end
  end

  describe "#show" do
    def req(params = {})
      get :show, params:
    end

    let(:category) do
      create(:menu_category).tap do |cat|
        cat.visibility.update!(public_visible: true)
      end
    end

    it { expect(instance).to respond_to(:show) }
    it { expect(described_class).to route(:get, "/v1/menu/categories/2").to(action: :show, format: :json, id: 2) }

    [
      { private_visible: false, public_visible: false },
      { private_visible: true, private_from: 1.week.ago, private_to: 1.day.ago, public_visible: false },
      { private_visible: false, public_from: 1.week.ago, public_to: 1.day.ago, public_visible: true },
      { private_visible: true, private_from: 1.week.from_now, public_visible: false },
      { private_visible: false, public_from: 1.week.from_now, public_visible: true }
    ].each do |visibility_options|
      context "with visibility #{visibility_options.inspect}, should not find by id" do
        before do
          category.visibility.update!(visibility_options)
          req(id: category.id)
        end

        it do
          expect(response).to have_http_status(:not_found)
          expect(json).to include(message: String)
        end
      end

      context "with visibility #{visibility_options.inspect}, should not find by secret" do
        before do
          category.visibility.update!(visibility_options)
          req(id: category.secret)
        end

        it do
          expect(response).to have_http_status(:not_found)
          expect(json).to include(message: String)
        end
      end
    end

    [
      { private_visible: true, public_visible: false },
      { private_visible: true, private_from: 1.hour.ago, private_to: 1.hour.from_now, public_visible: false },
      { private_visible: true, public_visible: true }
    ].each do |visibility_options|
      context "with visibility #{visibility_options.inspect} should be able to find by secret" do
        before do
          category.visibility.update!(visibility_options)
          req(id: category.secret)
        end

        it do
          expect(response).to have_http_status(:ok)
          expect(json).to include(item: Hash)
          expect(json.dig(:item, :id)).to eq(category.id)
        end
      end
    end

    [
      { private_visible: false, public_visible: true },
      { private_visible: true, public_visible: true },
      { private_visible: false, public_from: 1.hour.ago, public_to: 1.hour.from_now, public_visible: true }
    ].each do |visibility_options|
      context "with visibility #{visibility_options.inspect} should be able to find by id" do
        before do
          category.visibility.update!(visibility_options)
          req(id: category.id)
        end

        it do
          expect(response).to have_http_status(:ok)
          expect(json).to include(item: Hash)
          expect(json.dig(:item, :id)).to eq(category.id)
        end
      end
    end

    context "basic" do
      subject do
        req(id: category.id)
        parsed_response_body[:item]
      end

      it do
        expect(category).to be_valid
        expect(category.visibility).to be_persisted
        expect(response).to be_successful
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_CATEGORY_STRUCTURE
      it {
        expect(subject).to include(
          parent_id: NilClass,
          name: NilClass,
          description: NilClass
        )
      }

      it { expect(subject[:images].count).to eq 0 }
    end

    context "should include translations" do
      subject { parsed_response_body[:item] }

      before do
        Mobility.with_locale(:en) { category.update(name: "test-en") }
        Mobility.with_locale(:it) { category.update(name: "test-it") }

        req(id: category.id)
      end

      it do
        expect(subject).to include(translations: Hash)
        expect(subject[:translations]).to include(name: Hash)
        expect(subject.dig(:translations, :name)).to include(en: "test-en")
        expect(subject.dig(:translations, :name)).to include(it: "test-it")
      end
    end

    context "when category is inactive" do
      subject { response }

      before do
        category.update!(status: :inactive)
        req(id: category.id)
      end

      it_behaves_like NOT_FOUND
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

    context "when category has images" do
      subject do
        req(id: category.id)
        parsed_response_body[:item]
      end

      before { category.images << create_list(:image, 2, :with_attached_image) }

      it do
        expect(category).to be_valid
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_CATEGORY_STRUCTURE
      it {
        expect(subject).to include(
          parent_id: NilClass,
          name: NilClass,
          description: NilClass
        )
      }

      it { expect(subject[:images].count).to eq 2 }
    end

    context "when category has parent" do
      subject do
        req(id: category.id)
        parsed_response_body[:item]
      end

      let(:parent) { create(:menu_category) }
      let(:category) { create(:menu_category, parent:, visibility: nil) }

      it do
        expect(category).to be_valid
        expect(category.parent).to be_a(Menu::Category)
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_CATEGORY_STRUCTURE, skip_visibility: true
      it {
        expect(subject).to include(
          parent_id: Integer,
          name: NilClass,
          description: NilClass,
          parent: Hash
        )
      }
    end

    context "when category has name" do
      subject { parsed_response_body[:item] }

      before do
        category.update!(name: "test")
        category.reload
        req(id: category.id)
      end

      it do
        expect(category.name).to eq "test"
        expect(category).to be_valid
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_CATEGORY_STRUCTURE
      it { is_expected.to include(name: "test") }
    end

    context "when category has description (in another language)" do
      subject { parsed_response_body[:item] }

      before do
        I18n.locale = (I18n.available_locales - [I18n.default_locale]).sample
        category.update!(description: "test-#{I18n.locale}")
        category.reload
        req(id: category.id, locale: I18n.locale)
      end

      after { I18n.locale = I18n.default_locale }

      it do
        expect(category.description).to eq "test-#{I18n.locale}"
        expect(category).to be_valid
        expect(response).to have_http_status(:ok)
      end

      it_behaves_like MENU_CATEGORY_STRUCTURE
      it { is_expected.to include(description: "test-#{I18n.locale}") }
    end
  end
end
