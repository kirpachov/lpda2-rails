# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /v1/admin/public_messages" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let(:headers) { auth_headers }
  let(:params) { { key:, text: } }
  let(:key) { "position#{SecureRandom.hex}" }
  let(:text) { { it: text_it, en: text_en } }
  let(:text_it) { "Ciao" }
  let(:text_en) { "Hello" }

  def req(p = params, h = headers)
    post "/v1/admin/public_messages", headers: h, params: p
  end

  context "when not authenticated" do
    let(:headers) { {} }

    before { req }

    it do
      expect(response).to have_http_status(:unauthorized)
      expect(json).to include(message: String)
    end
  end

  context "when making basic request" do
    it do
      expect { req }.to change(PublicMessage, :count).by(1)
        .and(change { PublicMessage.where(key:).count }.by(1))
    end

    context "when checking response" do
      before { req }

      it do
        expect(response).to be_successful
        expect(json).not_to include(message: String)
        expect(json).to be_a(Hash)
        expect(json[:item]).to include(key: String, text: String, translations: Hash)
        expect(json[:item][:translations]).to include(text: Hash)
        expect(json[:item][:id]).to be_blank
        expect(json[:item]["id"]).to be_blank
      end
    end
  end

  context "when same key already exists" do
    let!(:message) { create(:public_message, key:) }

    it do
      expect { req }.to not_change(PublicMessage, :count)
        .and(change { message.reload.text })
    end

    context "when checking response" do
      before { req }

      it do
        expect(response).to be_successful
        expect(json).not_to include(message: String)
        expect(json).to be_a(Hash)
        expect(json[:item]).to include(key: String, text: String, translations: Hash)
        expect(json[:item][:translations]).to include(text: Hash)
        expect(json[:item][:id]).to be_blank
        expect(json[:item]["id"]).to be_blank
      end
    end
  end

  context "after request, the message will be available in the public endpoint" do
    before do
      req
      get "/v1/public_data"
    end

    it do
      expect(response).to be_successful
      expect(json).to include(public_messages: Hash)
      expect(json[:public_messages]).to include(key)
      expect(json[:public_messages][key]).to be_a(String)
    end
  end
end
