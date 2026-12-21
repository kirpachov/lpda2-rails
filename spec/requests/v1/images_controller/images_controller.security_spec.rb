# frozen_string_literal: true

require "rails_helper"

RSpec.describe "V1::ImagesController security" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let!(:active_image) { create(:image, :with_attached_image) }
  let!(:deleted_image) { create(:image, :with_attached_image, status: "deleted") }

  describe "GET /v1/images" do
    context "when not authenticated" do
      it "lists only active images" do
        get "/v1/images"
        expect(response).to have_http_status(:ok)
        expect(json[:items].pluck(:id)).to eq [active_image.id]
      end

      it "can't list deleted images by passing status=deleted" do
        get "/v1/images", params: { status: "deleted" }
        expect(response).to have_http_status(:ok)
        expect(json[:items].pluck(:id)).not_to include(deleted_image.id)
      end
    end

    context "when authenticated" do
      it "can still filter deleted images" do
        get "/v1/images", params: { status: "deleted" }, headers: auth_headers
        expect(response).to have_http_status(:ok)
        expect(json[:items].pluck(:id)).to eq [deleted_image.id]
      end
    end
  end

  describe "GET /v1/images/:id/download" do
    before { get "/v1/images/#{active_image.id}/download" }

    it { expect(response).to have_http_status(:ok) }
    it { expect(response.headers["Content-Security-Policy"]).to include("sandbox") }
    it { expect(response.headers["Content-Security-Policy"]).to include("default-src 'none'") }
    it { expect(response.headers["X-Content-Type-Options"]).to eq "nosniff" }
    it { expect(response.body.bytesize).to be_positive }
  end

  describe "GET /v1/images/key/:key" do
    let!(:keyed) { create(:image, :with_attached_image, :with_key) }

    before { get "/v1/images/key/#{keyed.key}" }

    it { expect(response).to have_http_status(:ok) }
    it { expect(response.headers["Content-Security-Policy"]).to include("sandbox") }
  end

  describe "PATCH /v1/images/:id with an invalid image" do
    it "returns 422 once (no double render)" do
      allow_any_instance_of(Image).to receive(:valid?).and_return(false) # rubocop:disable RSpec/AnyInstance
      patch "/v1/images/#{active_image.id}", headers: auth_headers
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
