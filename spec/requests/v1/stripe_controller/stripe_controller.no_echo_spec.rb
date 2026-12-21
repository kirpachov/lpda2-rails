# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /v1/stripe/receive_event does not echo params" do
  before do
    event = Struct.new(:id).new("evt_123")
    call = instance_double(Stripe::ReceiveEvent, errors: ActiveModel::Errors.new(nil), invalid?: false, event:)
    allow(Stripe::ReceiveEvent).to receive(:run).and_return(call)
  end

  it do
    post "/v1/stripe/receive_event", params: { id: "evt_123", secret_thing: "should-not-come-back" }
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("should-not-come-back")
    expect(json).to include(status: "ok", event_id: "evt_123")
  end
end
