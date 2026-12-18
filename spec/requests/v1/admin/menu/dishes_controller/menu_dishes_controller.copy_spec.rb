# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /v1/admin/menu/dishes/:id/copy" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let(:default_headers) { auth_headers }
  let(:default_params) { {} }
  let!(:dish) { create(:menu_dish, price: 12) }

  def req(id: dish.id, params: default_params, headers: default_headers)
    post "/v1/admin/menu/dishes/#{id}/copy", headers:, params:
  end

  def new_dish
    Menu::Dish.find(json[:item][:id])
  end

  context "when not authenticated" do
    let(:default_headers) { {} }

    it do
      expect { req }.not_to change(Menu::Dish, :count)
      expect(response).to have_http_status(:unauthorized)
    end
  end

  context "with a plain dish" do
    it do
      expect { req }.to change(Menu::Dish, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(new_dish.id).not_to eq dish.id
      expect(new_dish.price).to eq 12
    end
  end

  context "with images, one of them deleted" do
    let!(:image) { create(:image, :with_attached_image) }
    let!(:deleted_image) { create(:image, :with_attached_image, status: "deleted") }

    before { dish.images = [image, deleted_image] }

    context "with copy_images=full (default)" do
      it "copies only the visible image, into a new file" do
        expect { req }.to change(Image, :count).by(1).and change(ActiveStorage::Blob, :count).by(1)
        expect(response).to have_http_status(:ok)

        copied = new_dish.images.sole
        expect(copied.id).not_to eq image.id
        expect(copied.attached_image.blob.id).not_to eq image.attached_image.blob.id
        expect(copied.attached_image.download).to eq image.attached_image.download
        expect(copied.attached_image.blob.content_type).to eq image.attached_image.blob.content_type
      end
    end

    context "with copy_images=link" do
      let(:default_params) { { copy_images: "link" } }

      it do
        expect { req }.not_to change(Image, :count)
        expect(new_dish.images.pluck(:id)).to eq [image.id]
      end
    end

    context "with copy_images=none" do
      let(:default_params) { { copy_images: "none" } }

      it do
        expect { req }.not_to change(Image, :count)
        expect(new_dish.images.count).to eq 0
      end
    end
  end

  context "with invalid copy_images" do
    it do
      expect { req(params: { copy_images: "wrong" }) }.not_to change(Menu::Dish, :count)
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
