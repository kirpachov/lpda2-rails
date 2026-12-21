# frozen_string_literal: true

require "rails_helper"

# The test environment uses :null_store: here a real bounded MemoryStore is used to check how
# ApplicationController#cache_action_response behaves.
RSpec.describe "GET /v1/public_data caching" do
  let(:store) { ActiveSupport::Cache::MemoryStore.new(size: 1.megabyte) }

  before do
    allow(Rails).to receive(:cache).and_return(store)
  end

  def req(params: {})
    get "/v1/public_data", params:
  end

  it "computes the data once and serves it from the cache" do
    allow(Setting).to receive(:all).and_call_original
    req
    req
    expect(response).to have_http_status(:ok)
    expect(Setting).to have_received(:all).once
  end

  it "expires entries after a minute" do
    allow(Setting).to receive(:all).and_call_original
    req
    travel_to(61.seconds.from_now) { req }
    expect(Setting).to have_received(:all).twice
  end

  it "never calls delete_matched (it scanned the whole cache on every miss)" do
    allow(store).to receive(:delete_matched).and_call_original
    5.times { |i| req(params: { "junk#{i}" => SecureRandom.hex }) }
    expect(store).not_to have_received(:delete_matched)
  end

  it "keeps the cache bounded even with many random params" do
    300.times { |i| req(params: { "junk#{i}" => SecureRandom.hex(200) }) }
    expect(response).to have_http_status(:ok)
    expect(store.instance_variable_get(:@cache_size)).to be <= 1.megabyte
  end

  it "uses expires_in" do
    allow(store).to receive(:fetch).and_call_original
    req
    expect(store).to have_received(:fetch).with(a_string_including("v1/public_data#index"), hash_including(expires_in: 1.minute))
  end
end
