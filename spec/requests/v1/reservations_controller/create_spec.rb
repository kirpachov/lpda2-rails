# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /v1/reservations" do
  let(:params) do
    {
      first_name: "Mario",
      last_name: "Rossi",
      datetime:,
      adults: 2,
      children: 0,
      email: "mario.rossi@example.com",
      phone: "+393331234567",
      notes: "",
      lang: "en"
    }
  end

  let(:now) { Time.zone.now.beginning_of_day + 12.hours }

  before do
    CreateMissingImages.run!
    Setting[:reservation_max_days_in_advance] = 0
    create(:reservation_turn, weekday: now.wday, starts_at: DateTime.parse("12:00"), ends_at: DateTime.parse("23:00"))
  end

  def req
    travel_to(now) { post "/v1/reservations", params: }
  end

  context "when reservation_min_hours_in_advance is set (security: enforced by the API, not only the form)" do
    before { Setting[:reservation_min_hours_in_advance] = 2 }

    context "when the datetime is inside the min-hours window" do
      let(:datetime) { "#{now.to_date} 13:00" }

      it do
        expect { req }.not_to change(Reservation, :count)
        expect(response).to have_http_status(:unprocessable_entity)
        expect(json.dig(:details, :datetime)).to be_present
      end
    end

    context "when the datetime is exactly at the limit" do
      let(:datetime) { "#{now.to_date} 14:00" }

      it do
        expect { req }.to change(Reservation, :count).by(1)
        expect(response).to have_http_status(:ok)
      end
    end

    context "when the datetime is after the limit" do
      let(:datetime) { "#{now.to_date} 19:00" }

      it do
        expect { req }.to change(Reservation, :count).by(1)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  context "when reservation_min_hours_in_advance is 0" do
    before { Setting[:reservation_min_hours_in_advance] = 0 }

    let(:datetime) { "#{now.to_date} 13:00" }

    it do
      expect { req }.to change(Reservation, :count).by(1)
      expect(response).to have_http_status(:ok)
    end
  end

  context "reservation_created cookie (security)" do
    before { Setting[:reservation_min_hours_in_advance] = 0 }

    let(:datetime) { "#{now.to_date} 19:00" }

    it "is HttpOnly" do
      req
      set_cookie = Array(response.headers["Set-Cookie"]).join("\n")
      expect(set_cookie).to match(/reservation_created=[^;\n]+;.*httponly/i)
    end
  end
end
