# frozen_string_literal: true

require "rails_helper"

RSpec.describe "PATCH /v1/admin/settings/:key" do
  include_context REQUEST_AUTHENTICATION_CONTEXT
  let(:current_user_root_at) { Time.zone.now }

  let(:headers) { auth_headers }
  let(:params) { { value: } }

  let(:value) { "en" }
  let(:key) { "default_language" }

  def req(k = key, p = params, h = headers)
    patch "#{settings_path}/#{k}", headers: h, params: p
  end

  before { Setting.create_missing }

  context "when not authenticated" do
    let(:headers) { {} }

    it do
      req
      expect(response).to have_http_status(:unauthorized)
      expect(json).to include(message: String)
    end
  end

  context "when current user is not root" do
    let(:current_user_root_at) { nil }

    before { req }

    it do
      expect(response).to have_http_status(:forbidden)
      expect(json).to include(message: String)
    end
  end

  context "when authenticated" do
    context "when setting invalid default_language" do
      let(:value) { "invalid" }
      let(:key) { "default_language" }

      it do
        req
        expect(response).to have_http_status(:unprocessable_entity)
        expect(json).to include(message: String)
      end
    end

    context "when settings exist" do
      subject { json }

      before { req }

      it do
        expect(response).to be_successful
      end

      it do
        is_expected.to be_a(Hash)
        is_expected.not_to be_empty
      end
    end

    context "when setting default_language to 'en'" do
      let(:value) { "en" }
      let(:key) { "default_language" }

      before do
        Setting.find_by(key: :default_language).update!(value: :it)
      end

      it do
        expect { req }.to change { Setting.find_by(key: :default_language).value }.from("it").to("en")
          .and(change { Setting.find_by(key: :default_language).updated_at })
          .and(not_change { Setting.where.not(key: :default_language).order(:id).pluck(:updated_at) })
        expect(json["value"]).to eq("en")
        expect(json["key"]).to eq("default_language")
      end

      it do
        req
        expect(json).to include(:key, :value, :updated_at)
      end
    end

    context "when setting default_language to 'it'" do
      let(:value) { "it" }
      let(:key) { "default_language" }

      before do
        Setting.find_by(key: :default_language).update!(value: :en)
      end

      it do
        expect { req }.to change { Setting.find_by(key: :default_language).value }.from("en").to("it")
          .and(change { Setting.find_by(key: :default_language).updated_at })
          .and(not_change { Setting.where.not(key: :default_language).order(:id).pluck(:updated_at) })
        expect(json["value"]).to eq("it")
        expect(json["key"]).to eq("default_language")
      end

      it do
        req
        expect(json).to include(:key, :value, :updated_at)
      end
    end

    context "when unknown key" do
      let(:key) { "unknown" }

      it do
        req
        expect(response).to have_http_status(:not_found)
        expect(json).to include(message: String)
      end
    end

    context "when setting feedback_url to a valid url" do
      let(:value) { "https://forms.gle/some-feedback-form" }
      let(:key) { "feedback_url" }

      it do
        expect { req }.to change { Setting.find_by(key: :feedback_url).value }.to(value)
        expect(response).to be_successful
        expect(json["value"]).to eq(value)
      end
    end

    context "when setting feedback_url to an invalid url" do
      let(:value) { "not-a-url" }
      let(:key) { "feedback_url" }

      it do
        req
        expect(response).to have_http_status(:unprocessable_entity)
        expect(json).to include(message: String)
      end
    end
  end
end
