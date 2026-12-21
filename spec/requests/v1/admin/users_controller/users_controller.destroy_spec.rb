# frozen_string_literal: true

require "rails_helper"

RSpec.describe "DELETE /v1/admin/users/2" do
  include_context REQUEST_AUTHENTICATION_CONTEXT
  let(:current_user_root_at) { Time.zone.now }

  let(:headers) { auth_headers }
  let(:params) { {} }

  let(:user) { create(:user) }

  def req
    delete user_path(user), headers:, params:
  end

  context "when current user is not root" do
    let(:current_user_root_at) { nil }

    before { req }

    it do
      expect(response).to have_http_status(:forbidden)
      expect(json).to include(message: String)
    end
  end

  describe "when making a basic request" do
    it do
      expect { req }.to change { user.reload.status }.to("deleted")
      expect(response).to have_http_status(:no_content)
    end
  end

  context "when user is already deleted" do
    subject { response }

    before do
      user.update(status: "deleted")
      req
    end

    it { is_expected.to have_http_status(:not_found) }
    it { expect { req }.not_to(change { user.reload.status }) }
  end

  context "when user is not found" do
    subject { response }

    let(:user) { build(:user, id: 999_999_999) }

    before { req }

    it { is_expected.to have_http_status(:not_found) }
  end

  context "when not authenticated" do
    let(:headers) { {} }

    before do
      user
    end

    it do
      expect { req }.to not_change(User, :count)
        .and(not_change { User.order(:id).pluck(:status) })
        .and(not_change { User.order(:id).pluck(:updated_at) })
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
