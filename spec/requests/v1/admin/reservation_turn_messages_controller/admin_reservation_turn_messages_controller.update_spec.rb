# frozen_string_literal: true

require "rails_helper"

RSpec.shared_examples "failed request PATCH /v1/admin/reservation_turn_messages/<message-id>" do
  it do
    expect { req }.to(not_change { ReservationTurnMessage.all.as_json })
    expect(response).not_to have_http_status(:ok)
    expect(response).not_to have_http_status(:internal_server_error)
    expect(json).to include(message: String)
  end
end

RSpec.shared_examples "successful request PATCH /v1/admin/reservation_turn_messages/<message-id>" do
  it do
    expect { req }.to change { ReservationTurnMessage.all.as_json }
      .and(not_change { ReservationTurnMessage.count })
    expect(response).to have_http_status(:ok)
    expect(json).not_to include(message: String)
  end
end

RSpec.describe "PATCH /v1/admin/reservation_turn_messages/<message-id>" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let(:default_headers) { auth_headers }
  let(:default_params) do
    { from_date:, to_date:, message: }
  end

  let(:from_date) { nil }
  let(:to_date) { nil }
  let(:message) { { it: Faker::Lorem.sentence, en: Faker::Lorem.sentence } }

  let!(:turn_message) do
    create(:reservation_turn_message)
  end

  let(:turn_message_id) { turn_message.id }

  def req(message_id: turn_message_id, params: default_params, headers: default_headers)
    patch "/v1/admin/reservation_turn_messages/#{message_id}", headers:, params:
  end

  context "when not authenticated" do
    let(:default_headers) { {} }

    it do
      expect { req }.to not_change { Reservation.all.as_json }
        .and(not_change { ReservationTurnMessage.all.as_json })
    end

    it_behaves_like "failed request PATCH /v1/admin/reservation_turn_messages/<message-id>"

    it do
      req
      expect(response).to have_http_status(:unauthorized)
    end
  end

  context "when creating a basic message" do
    it_behaves_like "successful request PATCH /v1/admin/reservation_turn_messages/<message-id>"
  end

  pending "when providing turn_ids"
  pending "when providing invalid turn_ids, all changes will be reverted and 422 returned."

  context "when checking message" do
    let(:message) do
      { it: "message it", en: "message en" }
    end

    it_behaves_like "successful request PATCH /v1/admin/reservation_turn_messages/<message-id>"

    it do
      expect { req }.to(change { turn_message.reload.message_it }.to("message it"))
    end

    it do
      req
      expect(ReservationTurnMessage.last.message_it).to eq("message it")
    end

    it do
      expect { req }.to(change { turn_message.reload.message_en }.to("message en"))
    end

    it do
      req
      expect(ReservationTurnMessage.last.message_en).to eq("message en")
    end
  end

  context "checking from_date" do
    let(:from_date) { "2024-12-13" }

    it_behaves_like "successful request PATCH /v1/admin/reservation_turn_messages/<message-id>"

    it do
      expect { req }.to change { turn_message.reload.from_date }
        .and(change { ReservationTurnMessage.where(from_date:).count }.by(1))
    end
  end

  context "checking to_date" do
    let(:to_date) { "2024-12-23" }

    it_behaves_like "successful request PATCH /v1/admin/reservation_turn_messages/<message-id>"

    it do
      expect { req }.to change { turn_message.reload.to_date }
        .and(change { ReservationTurnMessage.where(to_date:).count }.by(1))
    end
  end

  context "when providing both from_date and to_date" do
    let(:to_date) { "2024-12-13" }
    let(:from_date) { "2024-12-13" }

    it_behaves_like "successful request PATCH /v1/admin/reservation_turn_messages/<message-id>"

    it do
      expect { req }.to change { turn_message.reload.to_date }
        .and(change { turn_message.reload.from_date })
    end
  end

  context "when from_date > to_date" do
    let(:to_date) { "2024-12-12" }
    let(:from_date) { "2024-12-13" }

    it_behaves_like "failed request PATCH /v1/admin/reservation_turn_messages/<message-id>"

    it do
      expect { req }.to not_change { turn_message.reload.to_date }
        .and(not_change { turn_message.reload.from_date })
    end
  end

  context "when providing non-existent turn message id" do
    let(:turn_message_id) { 99_999_999 }

    it_behaves_like "failed request PATCH /v1/admin/reservation_turn_messages/<message-id>"

    it do
      req
      expect(response).to have_http_status(:not_found)
    end
  end
end
