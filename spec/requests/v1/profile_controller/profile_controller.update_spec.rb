# frozen_string_literal: true

require "rails_helper"

RSpec.describe "PATCH /v1/profile" do
  include_context REQUEST_AUTHENTICATION_CONTEXT

  let(:default_headers) { auth_headers }
  let(:fullname) { "#{SecureRandom.hex} Mario Rossi" }
  let(:username) { "mario.rossi#{SecureRandom.hex}" }
  let(:default_params) { { fullname:, username: } }

  def req(headers: default_headers, params: default_params)
    patch "/v1/profile", headers:, params:
  end

  context "when user is not authenticated" do
    let(:default_headers) { {} }

    before { req }

    it do
      expect(json).to include(message: String)
      expect(response).to have_http_status(:unauthorized)
    end
  end

  context "when updating the fullname" do
    let(:default_params) { { fullname: } }

    it do
      expect { req }.to change { current_user.reload.fullname }.to(fullname)
      expect(response).to have_http_status(:ok)
    end
  end

  context "when updating the username" do
    let(:default_params) { { username: } }

    it do
      expect { req }.to change { current_user.reload.username }.to(username)
      expect(response).to have_http_status(:ok)
    end
  end

  context "checking response" do
    before { req }

    it do
      expect(response).to have_http_status(:ok)
    end

    it { expect(json).to include(user: Hash) }

    it {
      expect(json[:user]).to include(id: Integer, email: String, fullname: String, status: String, root_at: nil,
                                     can_root: current_user.can_root, created_at: String, updated_at: String)
    }

    it do
      expect(json[:user]).not_to include(:password)
      expect(json[:user]).not_to include(:password_digest)
      expect(json[:user]).not_to include(:enc_otp_key)
      expect(json[:user]).not_to include(:otp_key)
    end
  end
end
