# frozen_string_literal: true

require "rails_helper"

RSpec.shared_examples "failed /v1/admin/reservations/<id>/refund_payment" do
  it do
    expect { req }.to not_change { reservation.payment.status }
      .and(not_change { Reservation.all.as_json })
      .and(not_change { ReservationPayment.all.as_json })
    expect(response).not_to have_http_status(:ok)
    expect(json).to include(message: String)
  end
  # it { expect { req }.to(change { Nexi::HttpRequest.count }.by(1)) }
  # it { expect { req }.to(change { Nexi::HttpRequest.where(record: reservation).count }.by(1)) }
end

RSpec.describe "POST /v1/admin/reservations/<id>/refund_payment" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let(:default_headers) { auth_headers }
  let(:nexi_response) do
    {
      esito: "OK",
      idOperazione: reservation.payment.external_id,
      timeStamp: Time.zone.now.to_i * 1000,
      mac: SecureRandom.hex
    }
  end
  let(:default_params) do
    {}
  end

  let!(:reservation_payment) do
    create(:reservation_payment,
           reservation:,
           status: %i[paid authorized].sample,
           preorder_type: %w[html_nexi_payment html_nexi_authorization].sample)
  end

  let(:reservation) do
    create(:reservation)
  end

  before do
    reservation
    current_user
    current_user.update!(root_at: Time.zone.now)
  end

  def stub_nexi_server
    stub_request(:post,
                 "#{Config.app.dig!(:nexi_api_url)}/#{Config.app.dig!(:nexi_refund_payment_path)}").to_return do |_request|
      {
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: nexi_response.to_json
      }
    end
  end

  def req(id: reservation.id, params: default_params, headers: default_headers)
    stub_nexi_server
    post "/v1/admin/reservations/#{id}/refund_payment", headers:, params:
  end

  context "when not authenticated" do
    let(:default_headers) { {} }

    it do
      expect { req }.to not_change { Reservation.all.as_json }
        .and(not_change { ReservationPayment.all.as_json })
      expect(response).to have_http_status(:unauthorized)
      expect(json).to include(message: String)
    end
  end

  context "when current user is not root" do
    before { current_user.update!(root_at: nil) }

    it do
      expect { req }.to not_change { Reservation.all.as_json }
        .and(not_change { ReservationPayment.all.as_json })
      expect(response).to have_http_status(:forbidden)
      expect(json).to include(message: String)
    end
  end

  context "basic" do
    it do
      expect { req }.to change { reservation.reload.payment.status }.to("refunded")
        .and(change { Nexi::HttpRequest.count }.by(1))
        .and(change { Nexi::HttpRequest.where(record: reservation).count }.by(1))
      expect(response).to have_http_status(:ok)
      expect(json).not_to include(message: String)
    end

    # TODO: send email to customer
    pending "should have sent emails to customer"
  end

  context "when reservation is deleted" do
    before { reservation.deleted! }

    it_behaves_like "failed /v1/admin/reservations/<id>/refund_payment"
    it do
      expect { req }.to not_change { Nexi::HttpRequest.count }
        .and(not_change { Nexi::HttpRequest.where(record: reservation).count })
    end
  end

  context "when payment has status 'todo" do
    before { reservation.payment.update!(status: :todo) }

    it_behaves_like "failed /v1/admin/reservations/<id>/refund_payment"
    it do
      expect { req }.to not_change { Nexi::HttpRequest.count }
        .and(not_change { Nexi::HttpRequest.where(record: reservation).count })
    end
  end

  context "when nexi api(s) return blank response" do
    let(:nexi_response) { {} }

    it_behaves_like "failed /v1/admin/reservations/<id>/refund_payment"
    it do
      expect { req }.to change { Nexi::HttpRequest.count }.by(1)
        .and(change { Nexi::HttpRequest.where(record: reservation).count }.by(1))
    end
  end

  context "when nexi api(s) return invalid response" do
    let(:nexi_response) { { esito: "KO" } }

    it_behaves_like "failed /v1/admin/reservations/<id>/refund_payment"
    it do
      expect { req }.to change { Nexi::HttpRequest.count }.by(1)
        .and(change { Nexi::HttpRequest.where(record: reservation).count }.by(1))
    end
  end

  context "when payment gateway is 'stripe'" do
    before do
      stub_stripe_backend
    end

    let!(:reservation_payment) do
      create(:reservation_payment, :stripe_payment, reservation:)
    end

    it do
      expect { req }.to change { reservation.reload.payment.status }.to("refunded")
        .and(change { reservation.payment.stripe_payment_details.reload.refund_id }.from(nil))
      expect(json).not_to include(:message)
      expect(response).to be_successful
    end
  end
end
