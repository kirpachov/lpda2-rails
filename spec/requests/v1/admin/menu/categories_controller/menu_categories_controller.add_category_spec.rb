# frozen_string_literal: true

require "rails_helper"

# add_category copies the given category and puts the copy under :id.
# These examples are about the sub-categories that are copied with it.
RSpec.describe "POST /v1/admin/menu/categories/:id/add_category/:category_child_id" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let!(:menu) { create(:menu_category) }
  let!(:other_menu) { create(:menu_category) }
  let!(:child) { create(:menu_category, parent: other_menu, menu_visibility: nil) }
  let!(:grandchild) { create(:menu_category, parent: child, menu_visibility: nil) }

  def req(id: menu.id, category_child_id: other_menu.id)
    post "/v1/admin/menu/categories/#{id}/add_category/#{category_child_id}", headers: auth_headers
  end

  def copies
    Menu::Category.where.not(id: [menu, other_menu, child, grandchild].map(&:id))
  end

  it "copies the category with all its sub-categories under the menu" do
    expect { req }.to change(Menu::Category, :count).by(3)
    expect(response).to have_http_status(:ok)

    copy = menu.children.first
    expect(copy.root_id).to eq menu.id
    expect(copy.visibility_id).to be_nil
    expect(copy.children.count).to eq 1
    expect(copy.children.first.children.count).to eq 1
  end

  it "does not change the original category and its sub-categories" do
    expect { req }.not_to(change do
      Menu::Category.where(id: [other_menu, child, grandchild].map(&:id)).order(:id).pluck(:id, :parent_id, :root_id)
    end)
  end

  it "sets root_id of every copied category to the menu" do
    req
    expect(copies.pluck(:root_id).uniq).to eq [menu.id]
  end

  it "can add a sub-category to its own parent: the copy ends next to the original" do
    expect { req(id: other_menu.id, category_child_id: child.id) }.to change(Menu::Category, :count).by(2)
    expect(response).to have_http_status(:ok)
    expect(other_menu.children.count).to eq 2
    expect(copies.pluck(:root_id).uniq).to eq [other_menu.id]
  end

  # The copy would be created inside the tree that is being copied: Menu::CopyCategory refuses it.
  context "when :id is the added category itself, or one of its sub-categories" do
    {
      "the added category" => :other_menu,
      "a sub-category of the added category" => :child,
      "a sub-category on the last level" => :grandchild
    }.each do |description, category|
      it "returns 422 and does not copy anything when :id is #{description}" do
        expect do
          req(id: send(category).id, category_child_id: other_menu.id)
        end.not_to(change { [Menu::Category.count, Menu::Visibility.count] })

        expect(response).to have_http_status(:unprocessable_entity)
        expect(json[:message]).to include("sub-categories")
      end
    end

    it "returns 422 also when the category added to itself has no sub-categories" do
      expect do
        req(id: grandchild.id, category_child_id: grandchild.id)
      end.not_to(change { [Menu::Category.count, Menu::Visibility.count] })

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  context "when something of the added category cannot be copied" do
    before do
      grandchild.dishes << create(:menu_dish)
      allow_any_instance_of(Menu::Dish).to receive(:valid?).and_return(false)
    end

    it "returns 422 and does not copy anything" do
      expect { req }.not_to(change { [Menu::Category.count, Menu::Dish.count, Menu::DishesInCategory.count] })
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json[:message]).to be_present
    end
  end
end
