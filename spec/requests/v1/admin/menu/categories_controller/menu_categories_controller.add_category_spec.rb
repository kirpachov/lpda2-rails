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

  # KNOWN BUG, see the FIXME in V1::Admin::Menu::CategoriesController#add_category.
  # This example is `pending`: it is expected to fail. Once the bug is fixed rspec reports it as a failure
  # ("Expected pending ... to fail"): then just remove the `pending` line.
  it "sets root_id of every copied category to the menu" do
    req
    expect(copies.pluck(:root_id).uniq).to eq [menu.id]
  end
end
