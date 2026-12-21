# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /v1/auth/login" do
  let(:password) { SecureRandom.hex }
  let(:email) { Faker::Internet.email }
  let(:username) { "user#{SecureRandom.hex}" }
  let(:user) { create(:user, password:, email:) }

  let(:default_headers) { {} }
  let(:default_params) { { password:, email: } }

  def req(headers: default_headers, params: default_params)
    post login_auth_path, headers:, params:
  end

  context "when providing correct email and password" do
    before { user }

    it do
      expect { req }.to(change { RefreshToken.count }.by(1))
    end

    it do
      req
      expect(response).to have_http_status(:ok)
      expect(json).to include(jwt: String)
    end
  end

  context "when providing correct username and password" do
    before { user.update!(username:) }

    let(:default_params) { { password:, username: } }

    it do
      expect { req }.to(change { RefreshToken.count }.by(1))
    end

    it do
      req
      expect(response).to have_http_status(:ok)
      expect(json).to include(jwt: String)
    end
  end

  context "when providing correct username but calling param as email ({ email: <username> })" do
    before { user.update!(username:) }

    let(:default_params) { { password:, email: username } }

    it do
      expect { req }.to(change { RefreshToken.count }.by(1))
    end

    it do
      req
      expect(response).to have_http_status(:ok)
      expect(json).to include(jwt: String)
    end
  end

  context "when providing correct email but calling param as username ({ username: <email> })" do
    before { user.update!(username:) }

    let(:default_params) { { password:, username: email } }

    it do
      expect { req }.to(change { RefreshToken.count }.by(1))
    end

    it do
      req
      expect(response).to have_http_status(:ok)
      expect(json).to include(jwt: String)
    end
  end

  context "when user had already valid refresh tokens" do
    before do
      user
      req
    end

    it do
      expect { req }.to(change { RefreshToken.expired.count }.by(1))
    end

    it do
      expect { req }.to(change { RefreshToken.count }.by(1))
    end

    it do
      req
      expect(response).to have_http_status(:ok)
      expect(json).to include(jwt: String)
    end

    it do
      expect { req }.to(change { response.cookies["refresh_token"] })
    end

    it do
      expect(RefreshToken.not_expired.where(user:).count).to eq 1
    end

    it do
      req
      expect(RefreshToken.not_expired.where(user:).count).to eq 1
    end
  end

  context "when providing incorrect email and correct password" do
    before { user }

    let(:default_params) { { password:, email: Faker::Internet.email } }

    it do
      expect { req }.not_to(change { RefreshToken.count })
    end

    it do
      req
      expect(response).to have_http_status(:unauthorized)
      expect(json[:message]).to be_a(String)
      expect(json[:message]).to include("Email or password")
    end
  end

  context "when providing correct email and incorrect password" do
    before { user }

    let(:default_params) { { password: SecureRandom.hex, email: } }

    it do
      expect { req }.not_to(change { RefreshToken.count })
    end

    it do
      req
      expect(response).to have_http_status(:unauthorized)
      expect(json[:message]).to be_a(String)
      expect(json[:message]).to include("Email or password")
    end

    it do
      expect { req }.to change { user.reload.failed_attempts }.by(1)
    end
  end

  context "when providing incorrect email and correct password or vice versa, message should be the same" do
    before do
      user
      req(params: default_params.merge(email: Faker::Internet.email))
      expect(response).to have_http_status(:unauthorized)
      msg
    end

    let(:msg) { json[:message] }

    it do
      expect(msg).to be_a(String)
      expect(msg).to be_present
    end

    it do
      req(params: default_params.merge(password: SecureRandom.hex))
      expect(json[:message]).to eq msg
    end
  end

  context "when user had some valid reset password, they should be deleted or expired" do
    before do
      user
      create(:reset_password_secret, user:)
      create(:reset_password_secret, user: create(:user))
    end

    it do
      expect(user.reset_password_secrets.count).to eq 1
    end

    it do
      expect { req }.to(change { ResetPasswordSecret.not_expired.count }.by(-1))
    end
  end

  context "after many attempts, user will be temporarily locked." do
    before do
      user
      15.times do
        req(params: default_params.merge(password: SecureRandom.hex))
        expect(response).to have_http_status(:unauthorized)
      end
    end

    it "messages includes 'try again'" do
      req
      expect(response).to have_http_status(:unauthorized)
      expect(json[:message]).to include("locked")
      expect(json[:message]).to include("try again")
    end

    it "if tries to login with wrong credentials after some time, will get 401" do
      travel_to(1.hour.from_now) do
        req(params: default_params.merge(password: SecureRandom.hex))
        expect(response).to have_http_status(:unauthorized)
      end
    end

    it "if correct password, user's failed_attempts will be set to 0" do
      travel_to(1.hour.from_now) do
        expect { req(params: default_params) }.to(change { user.reload.failed_attempts }.to(0))
      end
    end

    it "if correct password, user's locked_at field will be set to nil" do
      travel_to(1.hour.from_now) do
        expect { req(params: default_params) }.to(change { user.reload.locked_at }.to(nil))
      end
    end

    it do
      travel_to(1.hour.from_now) do
        req(params: default_params)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  context "when failing many times, user will be blocked after as many attempts as max_login_attempts config" do
    before { user }

    let(:default_params) { { email:, password: SecureRandom.hex } }

    it do
      expect(user.failed_attempts).to eq 0
      expect(user.locked_at).to be_nil
    end

    it do
      (Rails.configuration.app[:max_login_attempts].to_i - 1).times do
        expect { req }.to change { user.reload.failed_attempts }.by(1)
      end

      expect { req }.to(change { user.reload.locked_at }.from(nil))
    end
  end
  context "when the account is temporarily locked (security)" do
    before do
      user
      Rails.configuration.app[:max_login_attempts].to_i.times do
        req(params: default_params.merge(password: SecureRandom.hex))
      end
      expect(user.reload.locked_at).to be_present
    end

    it "refuses the correct password while locked" do
      req
      expect(response).to have_http_status(:unauthorized)
      expect(json).not_to include(:jwt)
    end

    it "does not reset the lock when the correct password is provided" do
      expect { req }.not_to(change { user.reload.locked_at })
    end

    it "does not reset failed attempts when the correct password is provided" do
      expect { req }.not_to(change { user.reload.failed_attempts })
    end

    it "gives the same answer for a correct and a wrong password" do
      req
      correct_password_answer = [response.status, json[:message], json[:details]]

      req(params: default_params.merge(password: SecureRandom.hex))
      wrong_password_answer = [response.status, json[:message], json[:details]]

      expect(correct_password_answer).to eq wrong_password_answer
    end

    it "does not create refresh tokens" do
      expect { req }.not_to change(RefreshToken, :count)
    end

    it "lets the user in once the lock has expired" do
      travel_to(1.hour.from_now) do
        req
        expect(response).to have_http_status(:ok)
        expect(json).to include(jwt: String)
      end
    end
  end

  context "when the user is deleted (security)" do
    before { user.update!(status: "deleted") }

    it "gives the same message as a wrong email" do
      req
      deleted_answer = [response.status, json[:message]]

      req(params: default_params.merge(email: Faker::Internet.email))
      expect(deleted_answer).to eq [response.status, json[:message]]
    end
  end

  context "when email and username are blank (security)" do
    before { create(:user, password:, username: nil) }

    it "does not log in a user having no username" do
      req(params: { password: })
      expect(response).to have_http_status(:unauthorized)
      expect(json).not_to include(:jwt)
    end

    it do
      expect { req(params: { email: "", username: "", password: }) }.not_to change(RefreshToken, :count)
    end
  end
end
