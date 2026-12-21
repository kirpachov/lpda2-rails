# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GET /v1/reservations/:secret" do
  def req(secret = reservation.secret, params: default_params)
    get "/v1/reservations/#{secret}", params:
  end

  let(:default_params) { {} }

  let(:reservation) { create(:reservation) }
  let(:payment) { create(:reservation_payment, :stripe_authorization, status: "todo", reservation:) }

  before do
    stub_stripe_backend(
      responses: {
        get_checkout_session: StubStripeBackendHelper::STRIPE_RESPONSES[:checkout_session_retrieve_success_authorized]
      }
    )
  end

  context "normally should not need stripe APIs" do
    it "responds with 200 without changing anything" do
      expect { expect(req).to eq(200) }.to not_change(Log::StripeEvent, :count)
        .and(not_change { reservation.reload.as_json })
        .and(not_change { payment.reload.as_json })
    end
  end

  context "when providing ?reload_payment=true" do
    let(:default_params) { { reload_payment: true } }
    let(:payment) { create(:reservation_payment, :stripe_authorization, status: "todo", reservation:) }

    # it { expect { req }.to(change(Log::StripeEvent, :count)) }
    it "responds with 200 and authorizes the payment" do
      expect { expect(req).to eq(200) }.to not_change { reservation.reload.as_json }
        .and(change { payment.reload.status }.from("todo").to("authorized"))
    end
  end

  context "when providing ?reload_payment=true" do
    let(:default_params) { { reload_payment: true } }
    let(:payment) { create(:reservation_payment, :stripe_payment, status: "todo", reservation:) }

    before do
      stub_stripe_backend(
        responses: {
          get_checkout_session: StubStripeBackendHelper::STRIPE_RESPONSES[:checkout_session_retrieve_success_complete]
        }
      )
    end

    # it { expect { req }.to(change(Log::StripeEvent, :count)) }
    it "responds with 200 and marks the payment as paid" do
      expect { expect(req).to eq(200) }.to not_change { reservation.reload.as_json }
        .and(change { payment.reload.status }.from("todo").to("paid"))
    end
  end
end
