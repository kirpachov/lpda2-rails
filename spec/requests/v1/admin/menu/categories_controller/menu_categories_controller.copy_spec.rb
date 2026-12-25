# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /v1/admin/menu/categories/:id/copy" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let(:default_headers) { auth_headers }
  let(:default_params) { {} }
  let!(:menu) { create(:menu_category) }

  def req(id: menu.id, params: default_params, headers: default_headers)
    post "/v1/admin/menu/categories/#{id}/copy", headers:, params:
  end

  def new_menu
    Menu::Category.find(json[:item][:id])
  end

  def add_dish(category, status: "active", name: nil)
    dish = create(:menu_dish, status:)
    dish.update!(name:) if name
    category.dishes << dish
    dish
  end

  def add_child(parent, status: "active")
    create(:menu_category, parent:, status:, menu_visibility: nil)
  end

  context "when not authenticated" do
    let(:default_headers) { {} }

    it do
      expect { req }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:unauthorized)
    end
  end

  context "when category does not exist" do
    it do
      req(id: 999_999)
      expect(response).to have_http_status(:not_found)
    end
  end

  context "when category is deleted" do
    before { menu.update!(status: "deleted") }

    it do
      expect { req }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  context "with an empty category" do
    it do
      expect { req }.to change(Menu::Category, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(json[:item]).to include(id: Integer)
      expect(json[:item][:id]).not_to eq menu.id
      expect(new_menu.other).to include("copied_from" => menu.id)
    end
  end

  context "with invalid copy options" do
    it "rejects an invalid copy_images" do
      expect { req(params: { copy_images: "wrong" }) }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json).to include(message: String)
    end

    it "rejects an invalid copy_dishes" do
      expect { req(params: { copy_dishes: "wrong" }) }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "rejects an invalid copy_children" do
      expect { req(params: { copy_children: "link" }) }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  context "with dishes, some of them deleted" do
    let!(:first) { add_dish(menu, name: "First") }
    let!(:second) { add_dish(menu, status: "inactive", name: "Second") }
    let!(:deleted) { add_dish(menu, status: "deleted", name: "Deleted") }

    context "with copy_dishes=full (default)" do
      it "copies only the non-deleted dishes, as new dishes" do
        expect { req }.to change(Menu::Dish, :count).by(2)
        expect(response).to have_http_status(:ok)
        expect(new_menu.dishes.count).to eq 2
        expect(new_menu.dishes.pluck(:id)).not_to include(first.id, second.id, deleted.id)
        expect(new_menu.dishes.map(&:name)).to contain_exactly("First", "Second")
        expect(new_menu.dishes.pluck(:status)).to contain_exactly("active", "inactive")
      end

      it "keeps the dishes order" do
        req
        ordered = new_menu.menu_dishes_in_categories.order(:index).map { |dic| dic.dish.name }
        expect(ordered).to eq %w[First Second]
      end

      it "does not touch the original menu" do
        expect { req }.not_to(change { menu.reload.dishes.pluck(:id).sort })
      end
    end

    context "with copy_dishes=link" do
      let(:default_params) { { copy_dishes: "link" } }

      it "links only the non-deleted dishes" do
        expect { req }.not_to change(Menu::Dish, :count)
        expect(response).to have_http_status(:ok)
        expect(new_menu.dishes.pluck(:id)).to contain_exactly(first.id, second.id)
      end
    end

    context "with copy_dishes=none" do
      let(:default_params) { { copy_dishes: "none" } }

      it do
        expect { req }.not_to change(Menu::Dish, :count)
        expect(new_menu.dishes.count).to eq 0
      end
    end
  end

  context "with sub-categories, some of them deleted" do
    let!(:child) { add_child(menu) }
    let!(:inactive_child) { add_child(menu, status: "inactive") }
    let!(:deleted_child) { add_child(menu, status: "deleted") }
    let!(:grandchild) { add_child(child) }
    let!(:deleted_grandchild) { add_child(child, status: "deleted") }

    before do
      add_dish(child, name: "Child dish")
      add_dish(child, status: "deleted", name: "Deleted child dish")
      add_dish(grandchild, name: "Grandchild dish")
      add_dish(deleted_child, name: "Dish in deleted child")
    end

    it "copies the tree without the deleted parts" do
      # new menu + child + inactive_child + grandchild
      expect { req }.to change(Menu::Category, :count).by(4)
      expect(response).to have_http_status(:ok)

      expect(new_menu.children.pluck(:status)).to contain_exactly("active", "inactive")
      new_child = new_menu.children.find_by(status: "active")
      expect(new_child.children.count).to eq 1
      expect(new_child.dishes.map(&:name)).to eq ["Child dish"]
      expect(new_child.children.first.dishes.map(&:name)).to eq ["Grandchild dish"]
    end

    it "copies only the dishes of non-deleted categories" do
      expect { req }.to change(Menu::Dish, :count).by(2)
    end

    it "sets root and parent of the copied children to the new tree" do
      req
      new_ids = [new_menu.id] + new_menu.children.pluck(:id)
      Menu::Category.where(root_id: new_menu.id).find_each do |copied|
        expect(new_ids + Menu::Category.where(parent_id: new_ids).pluck(:id)).to include(copied.id)
      end
      expect(new_menu.children.pluck(:root_id).uniq).to eq [new_menu.id]
    end

    it "sets root of the copied grandchildren to the new menu, leaving the original tree as it was" do
      expect { req }.not_to(change { Menu::Category.where(root_id: menu.id).order(:id).pluck(:id, :parent_id) })

      new_child = new_menu.children.find_by(status: "active")
      expect(new_child.children.pluck(:parent_id, :root_id)).to eq [[new_child.id, new_menu.id]]
    end

    context "with copy_children=none" do
      let(:default_params) { { copy_children: "none" } }

      it do
        expect { req }.to change(Menu::Category, :count).by(1)
        expect(new_menu.children.count).to eq 0
      end
    end
  end

  context "with images" do
    let!(:image) { create(:image, :with_attached_image) }
    let!(:deleted_image) { create(:image, :with_attached_image, status: "deleted") }

    before { menu.images = [image, deleted_image] }

    context "with copy_images=full (default)" do
      it "creates a new image with its own file, skipping deleted images" do
        expect { req }.to change(Image, :count).by(1).and change(ActiveStorage::Blob, :count).by(1)
        expect(response).to have_http_status(:ok)

        expect(new_menu.images.count).to eq 1
        copied = new_menu.images.first
        expect(copied.id).not_to eq image.id
        expect(copied.attached_image.blob.id).not_to eq image.attached_image.blob.id
        expect(copied.attached_image.blob.checksum).to eq image.attached_image.blob.checksum
        expect(copied.attached_image.download).to eq image.attached_image.download
        expect(copied.url).not_to eq image.url
      end

      it "does not download the original file into memory" do
        expect_any_instance_of(Image).not_to receive(:file) # rubocop:disable RSpec/AnyInstance
        req
        expect(response).to have_http_status(:ok)
      end
    end

    context "with copy_images=link" do
      let(:default_params) { { copy_images: "link" } }

      it "links the same image" do
        expect { req }.not_to change(Image, :count)
        expect(new_menu.images.pluck(:id)).to eq [image.id]
      end
    end

    context "with copy_images=none" do
      let(:default_params) { { copy_images: "none" } }

      it do
        expect { req }.not_to change(Image, :count)
        expect(new_menu.images.count).to eq 0
      end
    end

    context "when a child category has images too" do
      let!(:child) { add_child(menu) }

      before { child.images = [create(:image, :with_attached_image)] }

      it "copies the images of the whole tree" do
        expect { req }.to change(Image, :count).by(2)
        expect(new_menu.children.first.images.count).to eq 1
      end
    end
  end

  context "with parent_id" do
    let!(:other_menu) { create(:menu_category) }
    let!(:child) { add_child(menu) }

    it "can copy a sub-category under another menu" do
      req(id: child.id, params: { parent_id: other_menu.id })
      expect(response).to have_http_status(:ok)
      expect(new_menu.parent_id).to eq other_menu.id
    end

    it "can copy a sub-category as a new root menu" do
      req(id: child.id, params: { parent_id: "" })
      expect(response).to have_http_status(:ok)
      expect(new_menu.parent_id).to be_nil
    end

    it "returns 422 and does not copy anything when parent_id is not the id of a category" do
      expect { req(id: child.id, params: { parent_id: 999_999_999 }) }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json[:message]).to be_present
    end

    # The copy would be created inside the tree that is being copied, and would never end.
    it "returns 422 and does not copy anything when parent_id is the copied category itself" do
      expect { req(id: menu.id, params: { parent_id: menu.id }) }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json[:message]).to include("sub-categories")
    end

    it "returns 422 and does not copy anything when parent_id is a sub-category of the copied category" do
      expect { req(id: menu.id, params: { parent_id: child.id }) }.not_to change(Menu::Category, :count)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json[:message]).to include("sub-categories")
    end

    it "can copy a category into itself when copy_children=none" do
      expect do
        req(id: menu.id, params: { parent_id: menu.id, copy_children: "none" })
      end.to change(Menu::Category, :count).by(1)

      expect(response).to have_http_status(:ok)
      expect(new_menu.parent_id).to eq menu.id
      expect(new_menu.children.count).to eq 0
    end

    context "when the sub-category has sub-categories on two more levels" do
      before { add_child(add_child(child)) }

      def copied_sub_categories(category = new_menu)
        category.children.flat_map { |item| [item, *copied_sub_categories(item)] }
      end

      def json_req(params)
        post "/v1/admin/menu/categories/#{child.id}/copy", headers: default_headers, params:, as: :json
      end

      it "sets root of the whole copy to the other menu" do
        expect { req(id: child.id, params: { parent_id: other_menu.id }) }.to change(Menu::Category, :count).by(3)
        expect(new_menu.root_id).to eq other_menu.id
        expect(copied_sub_categories.map(&:root_id)).to eq [other_menu.id, other_menu.id]
      end

      it "sets root of the copied sub-categories to the copy, when it becomes a new root menu" do
        expect { req(id: child.id, params: { parent_id: "" }) }.to change(Menu::Category, :count).by(3)
        expect(new_menu.root_id).to be_nil
        expect(copied_sub_categories.map(&:root_id)).to eq [new_menu.id, new_menu.id]
      end

      # The duplicate form of the frontend always sends parent_id in a JSON body: null when no parent is selected.
      it "copies as a new root menu with {parent_id: null} in a JSON body" do
        json_req(parent_id: nil)
        expect(response).to have_http_status(:ok)
        expect(new_menu.parent_id).to be_nil
        expect(new_menu.visibility).to be_present
        expect(copied_sub_categories.map(&:root_id)).to eq [new_menu.id, new_menu.id]
      end

      it "copies under the other menu with {parent_id: <number>} in a JSON body" do
        json_req(parent_id: other_menu.id)
        expect(response).to have_http_status(:ok)
        expect(new_menu.parent_id).to eq other_menu.id
        expect(copied_sub_categories.map(&:root_id)).to eq [other_menu.id, other_menu.id]
      end
    end
  end

  context "with a menu like production's 'Pranzo' (many deleted rows)" do
    before do
      3.times do
        sub = add_child(menu)
        5.times { |i| add_dish(sub, name: "Dish #{i}") }
        20.times { add_dish(sub, status: "deleted") }
      end
      5.times { add_child(menu, status: "deleted") }
    end

    it "copies only what is visible" do
      expect { req }.to change(Menu::Dish, :count).by(15).and change(Menu::Category, :count).by(4)
      expect(response).to have_http_status(:ok)
    end
  end
end
