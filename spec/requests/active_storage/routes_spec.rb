# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Active Storage routes" do
  let(:image) { create(:image, :with_attached_image) }
  let(:image_path) { URI.parse(image.url).path }

  describe "GET Image#url" do
    it "redirects to the file" do
      get image_path
      expect(response).to have_http_status(:found)
      expect(URI.parse(response.location).path).to start_with("/rails/active_storage/disk/")
    end

    it "serves the file after the redirect" do
      get image_path
      get URI.parse(response.location).request_uri
      expect(response).to have_http_status(:ok)
      expect(response.body.b).to eq image.download.b
    end

    it "returns 404 when the signed id is not valid" do
      get "/rails/active_storage/blobs/redirect/invalid/blob"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "routes that must stay closed" do
    it "does not allow direct uploads" do
      params = { blob: { filename: "a.png", byte_size: 1, checksum: "x", content_type: "image/png" } }
      expect { post "/rails/active_storage/direct_uploads", params: }.not_to change(ActiveStorage::Blob, :count)

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to eq("message" => "Endpoint not found")
    end

    it "does not allow PUT on the disk service" do
      put "/rails/active_storage/disk/some-token"
      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to eq("message" => "Endpoint not found")
    end
  end

  it "still answers with JSON on unknown endpoints" do
    get "/definitely-not-a-route"
    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq("message" => "Endpoint not found")
  end
end
