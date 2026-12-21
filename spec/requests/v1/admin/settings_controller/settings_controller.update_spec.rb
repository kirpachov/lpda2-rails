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

    # Every key in Setting::DEFAULTS, except default_language and feedback_url which are tested above.
    {
      available_locales: {
        valid: ["it", "en", "it,en", "en,it"],
        invalid: [] # See the pending example below.
      },
      max_people_per_reservation: {
        valid: %w[1 25],
        invalid: ["0", "-1", "many", ""]
      },
      reservation_max_days_in_advance: {
        valid: %w[0 60],
        invalid: %w[-1 -0.5]
      },
      reservation_min_hours_in_advance: {
        valid: %w[0 1.5 24],
        invalid: %w[-1 -0.5]
      },
      reservation_min_hours_advance_cancel: {
        valid: %w[0 1.5 24],
        invalid: %w[-1 -0.5]
      },
      nexi_auto_refund_cancelled_reservations: {
        valid: %w[true false],
        invalid: ["yes", "1", "TRUE", ""]
      },
      cover_price: {
        valid: %w[0 2.5 10],
        invalid: %w[-1 -0.5]
      },
      instagram_landing_page_url: {
        valid: ["https://www.instagram.com/p/some-post/", ""],
        invalid: ["not-a-url", "https://example.com/some-post", "www.instagram.com/p/some-post/",
                  "ftp://www.instagram.com/p/some-post/"]
      }
    }.each do |setting_key, values|
      values[:valid].each do |valid_value|
        context "when setting #{setting_key} to #{valid_value.inspect} (valid)" do
          let(:key) { setting_key.to_s }
          let(:value) { valid_value }

          # Skips validations and makes sure the value is always different from the one being set.
          before { Setting.where(key:).update_all(value: "previous") }

          it do
            expect { req }.to change { Setting.find_by(key:).value }.from("previous").to(valid_value)
              .and(not_change { Setting.where.not(key:).order(:id).pluck(:value, :updated_at) })
            expect(response).to have_http_status(:ok)
            expect(json).to include(key:, value: valid_value)
          end
        end
      end

      values[:invalid].each do |invalid_value|
        context "when setting #{setting_key} to #{invalid_value.inspect} (invalid)" do
          let(:key) { setting_key.to_s }
          let(:value) { invalid_value }

          it do
            expect { req }.not_to(change { Setting.order(:id).pluck(:key, :value, :updated_at) })
            expect(response).to have_http_status(:unprocessable_entity)
            expect(json).to include(message: String)
            expect(json.dig(:details, :value)).to be_present
          end
        end
      end
    end

    context "when setting available_locales to an unknown language" do
      let(:key) { "available_locales" }
      let(:value) { "it,xx" }

      it do
        pending "KeyValueValidator only checks Arrays, but the value is always read back as a String"
        req
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end
end
