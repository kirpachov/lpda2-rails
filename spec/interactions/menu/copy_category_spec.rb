# frozen_string_literal: true

require "rails_helper"

RSpec.shared_examples "fail to copy category" do
  it "does not create any record" do
    models = [
      Menu::Category, Menu::DishesInCategory,
      Menu::Dish, Menu::AllergensInDish,
      Menu::Allergen, Menu::Tag,
      Menu::Ingredient, Menu::IngredientsInDish,
      Menu::TagsInDish, Image, ImageToRecord
    ]

    records_count_before = models.map(&:count)
    subject
    records_coune_after = models.map(&:count)
    expect(records_coune_after).to eq(records_count_before)
  end

  it "does not copy dishes" do
    expect { subject }.not_to(change { Menu::Dish.count })
    expect(subject.result.dishes.count).to eq 0
    expect(subject.result).not_to be_persisted
    expect(subject.errors.full_messages).not_to be_empty
    expect(subject).to be_invalid
  end
end

RSpec.describe Menu::CopyCategory, type: :interaction do
  describe "#execute" do
    subject { described_class.run(params:) }

    let!(:category) { create(:menu_category) }
    let!(:current_user) { create(:user) }
    let(:old) { category }
    let(:params) { { old:, current_user: } }

    context "basic" do
      before do
        old.images << create(:image, :with_attached_image)
        # old.parent = create(:menu_category)
        old.price = 10.0
        old.secret_desc = "secret_desc"
        old.other = { foo: "bar" }

        I18n.available_locales.each do |locale|
          Mobility.with_locale(locale) do
            old.name = "Category-#{locale}"
            old.description = "Description-#{locale}"
          end
        end

        old.save!
      end

      it "creates a new category" do
        expect { subject }.to change(Menu::Category, :count).by(1)
      end

      it "copies name in all languages" do
        I18n.available_locales.each do |locale|
          Mobility.with_locale(locale) do
            expect(subject.result.name).to eq "Category-#{locale}"
          end
        end
      end

      it "copies description in all languages" do
        I18n.available_locales.each do |locale|
          Mobility.with_locale(locale) do
            expect(subject.result.description).to eq "Description-#{locale}"
          end
        end
      end

      it "copies images" do
        expect { subject }.to change(Image, :count).by(1)
        expect(subject.result.images.count).to eq 1
        expect(subject.result.images.first.url).not_to eq old.images.first.url
      end

      it { expect { subject }.to change(Image, :count).by(1) }

      it "does not copy index" do
        expect(subject.result.index).to be_present
        expect(subject.result.index).not_to eq old.index
      end

      it "does not copy visibility_id" do
        expect(subject.result.visibility_id).to be_present
        expect(old.visibility_id).to be_present
        expect(subject.result.visibility_id).not_to eq old.visibility_id
      end

      it "does not copy secret" do
        expect(subject.result.secret).to be_present
        expect(old.secret).to be_present
        expect(subject.result.secret).not_to eq old.secret
      end

      it "does not copy id" do
        expect(subject.result.id).to be_present
        expect(subject.result.id).not_to eq old.id
      end

      it "does not copy created_at" do
        expect(subject.result.created_at).to be_present
        expect(subject.result.created_at).not_to eq old.created_at
      end

      it "does not copy updated_at" do
        expect(subject.result.updated_at).to be_present
        expect(subject.result.updated_at).not_to eq old.updated_at
      end

      it "does not copy secret_desc" do
        expect(old.secret_desc).to be_present
        expect(subject.result.secret_desc).to be_nil
      end

      it "does copy status" do
        expect(subject.result.status).to eq old.status
      end

      it "does copy other but adding information of original category." do
        expect(subject.result.other).to eq old.other.merge("copied_from" => old.id)
      end

      it "does copy price" do
        expect(subject.result.price.to_i).to be_positive
        expect(subject.result.price).to eq old.price
      end

      it "call is valid" do
        expect(subject).to be_valid
      end

      it "returns category" do
        expect(subject.result).to be_a(Menu::Category)
        expect(subject.result).to be_valid
        expect(subject.result).to be_persisted
      end

      context "when copies nephews, children of children" do
        let!(:olds) do
          create_list(:menu_category, 3, visibility: nil, parent: old).each do |child|
            create_list(:menu_category, 2, visibility: nil, parent: child)
          end
        end

        it do
          expect { subject }.to change { Menu::Category.count }.by(old.children.count * 2 + old.children.count + 1)
        end

        it do
          expect { subject }.not_to(change { [Menu::Category.where(root: old).count, Menu::Category.where(parent: old).count] })
          expect(Menu::Category.where(root: old).count).to eq Menu::Category.where(root: subject.result).count
          expect(Menu::Category.where(parent: old).count).to eq Menu::Category.where(parent: subject.result).count
        end
      end

      context "does copy all children" do
        before do
          create_list(:menu_category, 3, visibility: nil, parent: old)
        end

        context "checking mock data" do
          it { expect(old.children.count).to be_positive }
        end

        it { expect { subject }.to change { Menu::Category.count }.by(old.children.count + 1) }

        it "is successful" do
          subject.validate
          expect(subject.errors.full_messages).to be_empty
          expect(subject).to be_valid
        end

        it "copies children" do
          expect(subject.result.children.reload.count).to eq old.children.reload.count
          expect(subject.result.children.map(&:parent_id).uniq).to eq [subject.result.id]
          expect(subject.result.children.map(&:root_id).uniq).to eq [subject.result.id]

          I18n.available_locales.each do |locale|
            Mobility.with_locale(locale) do
              expect(subject.result.children.map(&:name)).to match_array(old.children.map(&:name))
            end
          end
        end
      end

      context "when providing {copy_children: 'none'}, should not copy children." do
        let(:params) { { old:, current_user:, copy_children: "none" } }

        before do
          create_list(:menu_category, 3, visibility: nil, parent: old)
        end

        context "checking mock data" do
          it { expect(old.children.count).to be_positive }
        end

        it do
          expect { subject }.to change { Menu::Category.count }.by(1)
          expect(subject.result.children.count).to eq 0
        end
      end

      it "enqueue a job to save the changes with current user info" do
        allow(SaveModelChangeJob).to receive(:perform_async).with(include("user_id" => current_user.id))
        subject
      end
    end

    context "if category is not root, does copy parent_id" do
      let(:category) { create(:menu_category, visibility: nil, parent: create(:menu_category)) }

      it "does copy parent_id" do
        expect(subject.result.parent_id).to be_present
        expect(subject.result.parent_id).to eq old.parent_id
      end
    end

    context 'copying dishes with {copy_dishes: "full"}' do
      let!(:dish) { create(:menu_dish) }
      let(:params) { { old:, current_user:, copy_dishes: "full" } }

      let!(:ingredient) { create(:menu_ingredient) }
      let!(:tag) { create(:menu_tag) }
      let!(:allergen) { create(:menu_allergen) }
      let!(:image) { create(:image, :with_attached_image) }

      before do
        dish.ingredients = [ingredient]
        dish.tags = [tag]
        dish.allergens = [allergen]
        category.dishes = [dish]
        dish.images = [image]
      end

      context "when category has sub-category (children)" do
        let(:sub_category) { create(:menu_category, visibility: nil, parent: category) }
        let(:sub_dish) { create(:menu_dish) }

        let!(:sub_ingredient) { create(:menu_ingredient) }
        let!(:sub_tag) { create(:menu_tag) }
        let!(:sub_allergen) { create(:menu_allergen) }
        let!(:sub_image) { create(:image, :with_attached_image) }

        before do
          sub_dish.ingredients = [sub_ingredient]
          sub_dish.tags = [sub_tag]
          sub_dish.allergens = [sub_allergen]
          sub_category.dishes = [sub_dish]
          sub_dish.images = [sub_image]
        end

        it do
          expect { subject }.to change { Menu::DishesInCategory.count }.by(2)
        end

        it do
          expect { subject }.to change { Menu::Dish.count }.by(2)
        end

        it do
          expect { subject }.to change { Menu::TagsInDish.count }.by(2)
        end

        it do
          expect { subject }.not_to(change { [Menu::Ingredient.count, Menu::Tag.count, Menu::Allergen.count, Image.count] })
        end
      end

      it { expect { subject }.to change { Menu::DishesInCategory.count }.by(1) }

      it "copies dishes" do
        expect { subject }.to change { Menu::Dish.count }.by(1)
        expect(subject.result.dishes.count).to eq 1
        expect(subject.result.dishes.first.name).to eq old.dishes.first.name
      end

      it do
        expect { subject }.not_to(change { [Menu::Ingredient.count, Menu::Tag.count, Menu::Allergen.count, Image.count] })
      end

      it do
        expect { subject }.to(change { Menu::IngredientsInDish.count }.by(1))
      end


      it do
        expect { subject }.to(change { Menu::TagsInDish.count }.by(1))
      end

      it do
        expect { subject }.to(change { Menu::AllergensInDish.count }.by(1))
      end


      it do
        expect { subject }.to(change { ImageToRecord.count }.by(1))
      end
    end

    context 'copying dishes with {copy_dishes: "link"}' do
      let!(:dish) { create(:menu_dish) }
      let(:params) { { old:, current_user:, copy_dishes: "link" } }

      let!(:ingredient) { create(:menu_ingredient) }
      let!(:tag) { create(:menu_tag) }
      let!(:allergen) { create(:menu_allergen) }
      let!(:image) { create(:image, :with_attached_image) }

      before do
        dish.ingredients = [ingredient]
        dish.tags = [tag]
        dish.allergens = [allergen]
        category.dishes = [dish]
        dish.images = [image]
      end

      context "when category has sub-category (children)" do
        let(:sub_category) { create(:menu_category, visibility: nil, parent: category) }
        let(:sub_dish) { create(:menu_dish) }

        let!(:sub_ingredient) { create(:menu_ingredient) }
        let!(:sub_tag) { create(:menu_tag) }
        let!(:sub_allergen) { create(:menu_allergen) }
        let!(:sub_image) { create(:image, :with_attached_image) }

        before do
          sub_dish.ingredients = [sub_ingredient]
          sub_dish.tags = [sub_tag]
          sub_dish.allergens = [sub_allergen]
          sub_category.dishes = [sub_dish]
          sub_dish.images = [sub_image]
        end

        it do
          expect { subject }.not_to(change { [Menu::Ingredient.count, Menu::Tag.count, Menu::Allergen.count, Image.count, Menu::TagsInDish.count, Menu::Dish.count] })
        end

        it do
          expect { subject }.to(change { Menu::DishesInCategory.count }.by(2))
        end
      end

      it { expect { subject }.to change { Menu::DishesInCategory.count }.by(1) }

      it "copies dishes" do
        expect { subject }.not_to(change { Menu::Dish.count })
        expect(subject.result.dishes.count).to eq 1
        expect(subject.result.dishes.first.name).to eq old.dishes.first.name
      end


        it do
          expect { subject }.to(change { Menu::DishesInCategory.count }.by(1))
        end

      it do
        expect { subject }.not_to(change { [Menu::Ingredient.count, Menu::Tag.count, Menu::Allergen.count, Image.count, Menu::IngredientsInDish.count, Menu::TagsInDish.count, Menu::AllergensInDish.count, ImageToRecord.count] })
      end
    end

    context 'NOT copying dishes with {copy_dishes: "none"}' do
      let!(:dish) { create(:menu_dish) }
      let(:params) { { old:, current_user:, copy_dishes: "none" } }

      before { category.dishes = [dish] }

      it { expect { subject }.not_to(change { Menu::DishesInCategory.count }) }

      it "does not copy dishes" do
        expect { subject }.not_to(change { Menu::Dish.count })
        expect(subject.result.dishes.count).to eq 0
      end
    end

    context "when cannot save" do
      let!(:dish) { create(:menu_dish) }
      let!(:ingredient) { create(:menu_ingredient) }
      let!(:tag) { create(:menu_tag) }
      let!(:allergen) { create(:menu_allergen) }
      let!(:image) { create(:image, :with_attached_image) }

      let(:params) { { old:, current_user: } }

      before do
        dish.ingredients = [ingredient]
        dish.tags = [tag]
        dish.allergens = [allergen]
        category.dishes = [dish]
        category.images = [image]
      end

      it "check mock data" do
        expect(dish).to be_valid
        expect(ingredient).to be_valid
        expect(tag).to be_valid
        expect(allergen).to be_valid
        expect(category).to be_valid
        expect(image).to be_valid
        expect(category.dishes.count).to eq 1
        expect(category.images.count).to eq 1
        expect(dish.allergens.count).to eq 1
        expect(dish.tags.count).to eq 1
        expect(dish.ingredients.count).to eq 1
      end

      def prevent_save(model)
        allow_any_instance_of(model).to receive(:valid?).and_return(false)
        errors = ActiveModel::Errors.new(model)
        errors.add(:base, "Some error message")
        allow_any_instance_of(model).to receive(:errors).and_return(errors)
      end

      context "dish" do
        before { prevent_save(Menu::Dish) }

        it_behaves_like "fail to copy category"
      end

      # context "allergen" do
      #   before { prevent_save(Menu::Allergen) }

      #   it_behaves_like "fail to copy category"
      # end

      # context "tag" do
      #   before { prevent_save(Menu::Tag) }

      #   it_behaves_like "fail to copy category"
      # end

      # context "ingredient" do
      #   before { prevent_save(Menu::Ingredient) }

      #   it_behaves_like "fail to copy category"
      # end

      context "image" do
        before { prevent_save(Image) }

        it_behaves_like "fail to copy category"
      end
    end
  end

  context "params" do
    let(:current_user) { create(:user) }
    let(:old) { create(:menu_category) }

    it "when {current_user: User, old: Menu::Category}" do
      call = described_class.run(params: { current_user:, old: })
      call.validate
      expect(call.errors.full_messages).to be_empty
      expect(call).to be_valid
    end

    it "when {current_user: nil, old: Menu::Category}" do
      call = described_class.run(params: { current_user: nil, old: })
      call.validate
      expect(call.errors[:current_user]).to be_present
      expect(call.errors.full_messages).not_to be_empty
      expect(call).not_to be_valid
    end

    it "when {current_user: User, old: nil}" do
      call = described_class.run(params: { current_user:, old: nil })
      call.validate
      expect(call.errors[:old]).to be_present
      expect(call.errors.full_messages).not_to be_empty
      expect(call).not_to be_valid
    end

    it "when {}" do
      call = described_class.run(params: {})
      call.validate
      expect(call.errors[:old]).to be_present
      expect(call.errors[:current_user]).to be_present
      expect(call.errors.full_messages).not_to be_empty
      expect(call).not_to be_valid
    end

    it "when {current_user: User, old: Menu::Category, unsupported_key: 'some-value'}" do
      call = described_class.run(params: { current_user:, old:, unsupported_key: "some-value" })
      call.validate
      expect(call.errors[:params]).to be_present
      expect(call.errors.full_messages).not_to be_empty
      expect(call).not_to be_valid
    end

    it "when {current_user: User, old: Menu::Category, copy_dishes: 'invalid-value'}" do
      call = described_class.run(params: { current_user:, old:, copy_dishes: "invalid-value" })
      call.validate
      expect(call.errors[:copy_dishes]).to be_present
      expect(call.errors.full_messages).not_to be_empty
      expect(call).not_to be_valid
    end

    it "when {current_user: User, old: Menu::Category, copy_children: 'invalid-value'}" do
      call = described_class.run(params: { current_user:, old:, copy_children: "invalid-value" })
      call.validate
      expect(call.errors[:copy_children]).to be_present
      expect(call.errors.full_messages).not_to be_empty
      expect(call).not_to be_valid
    end

    it "when {current_user: User, old: Menu::Category, copy_images: 'invalid-value'}" do
      call = described_class.run(params: { current_user:, old:, copy_images: "invalid-value" })
      call.validate
      expect(call.errors[:copy_images]).to be_present
      expect(call.errors.full_messages).not_to be_empty
      expect(call).not_to be_valid
    end

    it "when {current_user: User, old: Menu::Category, copy_images: 'full'}" do
      call = described_class.run(params: { current_user:, old:, copy_images: "full" })
      call.validate
      expect(call.errors.full_messages).to be_empty
      expect(call).to be_valid
    end
  end

  # Corner cases about parent_id / root_id when the copied category has sub-categories on many levels.
  # root_id matters: Menu::Category.public_visible and the public menu search rely on it.
  describe "nested categories" do
    subject(:call) { described_class.run(params:) }

    let!(:current_user) { create(:user) }
    let(:params) { { old:, current_user:, parent_id: nil } }

    # Five levels: Dinner > Starters > Cold > Raw fish > Oysters
    let(:tree) do
      {
        "Starters" => { "Cold" => { "Raw fish" => { "Oysters" => {} } }, "Hot" => {} },
        "Mains" => { "Pasta" => {} },
        "Desserts" => {}
      }
    end

    let!(:old) { add_sub_categories(create(:menu_category, name: "Dinner"), tree) }
    let!(:original_ids) { [old.id, *descendants_of(old).map(&:id)] }
    let!(:starters) { sub_category(old, "Starters") }
    let!(:cold) { sub_category(old, "Cold") }
    let!(:oysters) { sub_category(old, "Oysters") }

    # Creates the sub-categories described by `sub_tree` ({ "name" => { "child name" => {} } }) under `parent`.
    def add_sub_categories(parent, sub_tree)
      sub_tree.each do |name, children|
        add_sub_categories(create(:menu_category, parent:, visibility: nil, name:), children)
      end

      parent
    end

    # All the categories below `category`, at any depth, deleted ones included.
    def descendants_of(category)
      Menu::Category.where(parent_id: category.id).order(:index, :id).flat_map do |child|
        [child, *descendants_of(child)]
      end
    end

    def sub_category(category, name)
      descendants_of(category).find { |item| item.name == name }
    end

    # [["name", [["child name", []]]]], in the order the categories have: comparing two of them compares the order too.
    def names_tree(category)
      Menu::Category.where(parent_id: category.id).order(:index, :id).map { |child| [child.name, names_tree(child)] }
    end

    def expected_names(sub_tree)
      sub_tree.map { |name, children| [name, expected_names(children)] }
    end

    # Categories created by the copy.
    def created_categories
      Menu::Category.where.not(id: original_ids)
    end

    context "when checking mock data" do
      it "has five levels" do
        expect(original_ids.size).to eq 9
        expect(names_tree(old)).to eq expected_names(tree)
        expect(oysters.parent.parent.parent.parent).to eq old
        expect(descendants_of(old).map(&:root_id).uniq).to eq [old.id]
      end
    end

    it "copies every level, keeping names and order" do
      expect { call }.to change(Menu::Category, :count).by(9)
      expect(call).to be_valid
      expect(names_tree(call.result)).to eq expected_names(tree)
    end

    it "sets root_id of every copied sub-category to the new root, whatever the level" do
      copies = descendants_of(call.result)

      expect(copies.size).to eq 8
      expect(copies.map(&:root_id).uniq).to eq [call.result.id]
    end

    it "does not leave any copy attached to the original tree" do
      expect { call }.not_to(change do
        [Menu::Category.where(root_id: original_ids).count, Menu::Category.where(parent_id: original_ids).count]
      end)

      copied_sub_categories = created_categories.where.not(id: call.result.id)
      expect(copied_sub_categories.pluck(:root_id).uniq).to eq [call.result.id]
      expect(copied_sub_categories.pluck(:parent_id) - created_categories.pluck(:id)).to be_empty
    end

    it "does not change the original tree" do
      expect { call }.not_to(change do
        Menu::Category.where(id: original_ids).order(:id).pluck(:id, :parent_id, :root_id, :index, :status)
      end)
    end

    it "makes the copy a root category: only the copy has a visibility" do
      expect(call.result.parent_id).to be_nil
      expect(call.result.root_id).to be_nil
      expect(call.result.visibility).to be_present
      expect(call.result.visibility_id).not_to eq old.visibility_id
      expect(descendants_of(call.result).map(&:visibility_id).uniq).to eq [nil]
    end

    context "when copying the copy" do
      let(:first_copy) { described_class.run!(params:) }
      let(:second_copy) { described_class.run!(params: params.merge(old: first_copy)) }

      it "builds a third independent tree" do
        expect { second_copy }.to change(Menu::Category, :count).by(18)
        expect(names_tree(second_copy)).to eq expected_names(tree)
        expect(descendants_of(second_copy).map(&:root_id).uniq).to eq [second_copy.id]
        expect(descendants_of(first_copy).map(&:root_id).uniq).to eq [first_copy.id]
        expect(descendants_of(old).map(&:root_id).uniq).to eq [old.id]
      end
    end

    context "when the sub-categories have been reordered" do
      before do
        sub_category(old, "Desserts").move(0)
        sub_category(old, "Hot").move(0)
      end

      it "keeps the order at every level" do
        expect(names_tree(old).map(&:first)).to eq %w[Desserts Starters Mains]
        expect(names_tree(call.result).map(&:first)).to eq %w[Desserts Starters Mains]
        expect(names_tree(sub_category(call.result, "Starters")).map(&:first)).to eq %w[Hot Cold]
      end
    end

    context "with deleted sub-categories on different levels" do
      before do
        create(:menu_category, parent: old, visibility: nil, status: "deleted", name: "Deleted on level 2")
        deleted = create(:menu_category, parent: cold, visibility: nil, status: "deleted", name: "Deleted on level 4")
        create(:menu_category, parent: deleted, visibility: nil, name: "Active, but inside a deleted one")
      end

      it "skips them and everything below them" do
        expect { call }.to change(Menu::Category, :count).by(9)
        expect(names_tree(call.result)).to eq expected_names(tree)
        expect(descendants_of(call.result).map(&:status).uniq).to eq ["active"]
      end
    end

    context "when the copied category is a sub-category" do
      context "without parent_id: the copy stays next to the original" do
        let(:params) { { old: starters, current_user: } }

        it "copies it under the same parent, after the existing sub-categories" do
          expect { call }.to change(Menu::Category, :count).by(5)
          expect(call.result.parent_id).to eq old.id
          expect(names_tree(old).map(&:first)).to eq %w[Starters Mains Desserts Starters]
          expect(names_tree(call.result)).to eq expected_names(tree["Starters"])
        end

        it "keeps the root of the original at every level, and no visibility" do
          expect([call.result, *descendants_of(call.result)].map(&:root_id).uniq).to eq [old.id]
          expect([call.result, *descendants_of(call.result)].map(&:visibility_id).uniq).to eq [nil]
        end
      end

      [nil, ""].each do |blank_parent_id|
        context "with parent_id: #{blank_parent_id.inspect}: the copy becomes a root category" do
          let(:params) { { old: cold, current_user:, parent_id: blank_parent_id } }

          it "has no parent, no root, and its own visibility" do
            expect { call }.to change(Menu::Category, :count).by(3).and change(Menu::Visibility, :count).by(1)
            expect(call.result.parent_id).to be_nil
            expect(call.result.root_id).to be_nil
            expect(call.result.visibility).to be_present
          end

          it "is the root of all the sub-categories copied with it" do
            expect(names_tree(call.result)).to eq expected_names(tree["Starters"]["Cold"])
            expect(descendants_of(call.result).map(&:root_id).uniq).to eq [call.result.id]
          end

          it "does not change the original tree" do
            expect { call }.not_to(change do
              Menu::Category.where(id: original_ids).order(:id).pluck(:id, :parent_id, :root_id, :index, :status)
            end)
          end
        end
      end
    end

    context "when parent_id is a sub-category of another tree" do
      let!(:other_root) { add_sub_categories(create(:menu_category, name: "Lunch"), "Specials" => { "Today" => {} }) }
      let!(:new_parent) { sub_category(other_root, "Today") }
      let(:params) { { old:, current_user:, parent_id: new_parent.id } }

      it "copies the whole tree under that sub-category" do
        expect { call }.to change(Menu::Category, :count).by(9)
        expect(call.result.parent_id).to eq new_parent.id
        expect(names_tree(new_parent)).to eq [["Dinner", expected_names(tree)]]
      end

      it "sets root_id of every copied category to the root of the other tree" do
        expect([call.result, *descendants_of(call.result)].map(&:root_id).uniq).to eq [other_root.id]
      end

      it "does not give a visibility to the copy, since it is not a root" do
        expect { call }.not_to change(Menu::Visibility, :count)
        expect(call.result.visibility_id).to be_nil
      end

      it "does not change the original tree" do
        expect { call }.not_to(change do
          Menu::Category.where(id: original_ids).order(:id).pluck(:id, :parent_id, :root_id, :index, :status)
        end)
      end

      context "when parent_id is a String, as it comes from the controller" do
        let(:params) { { old:, current_user:, parent_id: new_parent.id.to_s } }

        it do
          expect(call).to be_valid
          expect(call.result.parent_id).to eq new_parent.id
          expect(descendants_of(call.result).map(&:root_id).uniq).to eq [other_root.id]
        end
      end
    end

    context "when parent_id is not the id of a category" do
      [0, -1, "abc", 999_999_999].each do |invalid_parent_id|
        context "with parent_id: #{invalid_parent_id.inspect}" do
          let(:params) { { old:, current_user:, parent_id: invalid_parent_id } }

          it "is invalid and does not create anything" do
            expect { call }.not_to change(Menu::Category, :count)
            expect(call).not_to be_valid
            expect(call.errors[:parent_id]).to be_present
          end
        end
      end
    end

    context "when a sub-category on the last level cannot be copied" do
      before do
        oysters.dishes << create(:menu_dish)
        allow_any_instance_of(Menu::Dish).to receive(:valid?).and_return(false)
      end

      it "does not create anything, not even the levels copied before the failure" do
        expect { call }.not_to(change { [Menu::Category.count, Menu::Dish.count, Menu::DishesInCategory.count] })
        expect(call).not_to be_valid
        expect(call.errors.full_messages).not_to be_empty
        expect(call.result).not_to be_persisted
      end
    end

    # The new category would be created inside the tree that is being copied and found among the sub-categories
    # to copy: the copy never ended (SystemStackError), until Menu::CopyCategory#validate_parent_id refused it.
    context "when parent_id is the copied category itself, or one of its sub-categories" do
      # Safety net: should the validation ever go away, these examples fail at once instead of running for more
      # than 20 seconds before SystemStackError. The tree has 9 categories: no copy needs this many nested copies.
      let(:max_nested_copies) { original_ids.size * 3 }

      before do
        nested_copies = 0
        allow(described_class).to receive(:run!).and_wrap_original do |original, *args, **kwargs|
          nested_copies += 1
          raise "Endless copy: more than #{max_nested_copies} nested copies" if nested_copies > max_nested_copies

          original.call(*args, **kwargs)
        end
      end

      {
        "the copied category" => :old,
        "a direct sub-category of the copied category" => :starters,
        "a sub-category on the third level" => :cold,
        "a sub-category on the last level" => :oysters
      }.each do |description, category|
        context "with parent_id: id of #{description}" do
          let(:params) { { old:, current_user:, parent_id: send(category).id } }

          it "ends" do
            expect { call }.not_to raise_error
          end

          it "is invalid and does not create anything" do
            expect { call }.not_to change(Menu::Category, :count)
            expect(call).not_to be_valid
            expect(call.errors[:parent_id]).to be_present
          end
        end
      end

      context "with parent_id as a String, as it comes from the controller" do
        let(:params) { { old:, current_user:, parent_id: old.id.to_s } }

        it "is invalid and does not create anything" do
          expect { call }.not_to change(Menu::Category, :count)
          expect(call).not_to be_valid
          expect(call.errors[:parent_id]).to be_present
        end
      end

      context "when the copied category is a sub-category" do
        context "with parent_id: id of one of its own sub-categories" do
          let(:params) { { old: starters, current_user:, parent_id: oysters.id } }

          it "is invalid and does not create anything" do
            expect { call }.not_to change(Menu::Category, :count)
            expect(call).not_to be_valid
            expect(call.errors[:parent_id]).to be_present
          end
        end

        # The parent, and the other sub-categories of the parent, are outside the tree that is copied.
        context "with parent_id: id of its own parent" do
          let(:params) { { old: starters, current_user:, parent_id: old.id } }

          it "copies it next to the original" do
            expect { call }.to change(Menu::Category, :count).by(5)
            expect(call).to be_valid
            expect(names_tree(old).map(&:first)).to eq %w[Starters Mains Desserts Starters]
            expect([call.result, *descendants_of(call.result)].map(&:root_id).uniq).to eq [old.id]
          end
        end

        context "with parent_id: id of another sub-category of its parent" do
          let(:mains) { sub_category(old, "Mains") }
          let(:params) { { old: starters, current_user:, parent_id: mains.id } }

          it "copies it under that sub-category" do
            expect { call }.to change(Menu::Category, :count).by(5)
            expect(call).to be_valid
            expect(names_tree(mains).map(&:first)).to eq %w[Pasta Starters]
            expect([call.result, *descendants_of(call.result)].map(&:root_id).uniq).to eq [old.id]
          end
        end
      end

      context "with copy_children: 'none'" do
        let(:params) { { old:, current_user:, parent_id: old.id, copy_children: "none" } }

        it "works: there is nothing to copy again" do
          res = nil
          expect { res = call }.to change(Menu::Category, :count).by(1)
          expect(res.errors).to be_empty
          expect(res).to be_valid
          expect(call.result.parent_id).to eq old.id
          expect(call.result.root_id).to eq old.id
        end
      end
    end
  end
end
