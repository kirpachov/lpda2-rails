# frozen_string_literal: true

require "rails_helper"

RSpec.describe V1::Admin::ReservationsController, type: :controller do
  include_context CONTROLLER_UTILS_CONTEXT
  include_context CONTROLLER_AUTHENTICATION_CONTEXT
  # include_context TESTS_OPTIMIZATIONS_CONTEXT
  include_context SIDEKIQ_INLINE_TESTING

  let(:instance) { described_class.new }

  let(:user) { create(:user) }

  describe "PATCH #update_status" do
    let(:status) { "arrived" }
    let(:reservation) { create(:reservation) }

    it { expect(instance).to respond_to(:update_status) }

    it {
      expect(described_class).to route(:patch, "/v1/admin/reservations/2/status/arrived").to(status: "arrived",
                                                                                             action: :update_status, id: "2", format: :json)
    }

    def req(id = reservation.id, status2set = status)
      patch :update_status, params: { id:, status: status2set }
    end

    context "when user is not authenticated" do
      before { req }

      it_behaves_like UNAUTHORIZED
    end

    context "when user is authenticated" do
      before { authenticate_request }

      context "when trying to update a non-existing reservation" do
        subject { response }

        before { req(999_999) }

        it_behaves_like NOT_FOUND
      end

      context "when updating status to arrived" do
        let(:status) { "arrived" }

        it do
          expect { req }.to change { reservation.reload.status }.from(reservation.status).to(status)
          expect(parsed_response_body).to include(item: Hash)
          expect(parsed_response_body[:item]).to include(id: Integer, status:, created_at: String)
          expect(response).to have_http_status(:ok)
          expect(json[:item]).to have_key("cancelled_at")
          expect(json[:item]).to have_key(:cancelled_at)
          expect(json[:item][:cancelled_at]).to be_nil
        end
      end

      context "when updating status to noshow" do
        let(:status) { "noshow" }

        it do
          expect { req }.to change { reservation.reload.status }.from(reservation.status).to(status)
          expect(parsed_response_body).to include(item: Hash)
          expect(parsed_response_body[:item]).to include(id: Integer, status:, created_at: String)
          expect(response).to have_http_status(:ok)
          expect(json[:item]).to have_key("cancelled_at")
          expect(json[:item]).to have_key(:cancelled_at)
          expect(json[:item][:cancelled_at]).to be_nil
        end
      end

      context "when updating status to cancelled" do
        let(:status) { "cancelled" }

        it do
          expect { req }.to change { reservation.reload.status }.from(reservation.status).to(status)
          expect(parsed_response_body).to include(item: Hash)
          expect(parsed_response_body[:item]).to include(id: Integer, status:, created_at: String)
          expect(response).to have_http_status(:ok)
          expect(json[:item]).to have_key("cancelled_at")
          expect(json[:item]).to have_key(:cancelled_at)
          expect(json[:item][:cancelled_at]).to be_a(String)
          expect(json[:item][:cancelled_at]).to include(Time.now.strftime("%Y-%m-%d"))
        end
      end

      context "when updating status to deleted" do
        let(:status) { "deleted" }

        it do
          expect { req }.not_to(change { reservation.reload.status })
          expect(parsed_response_body).to include(message: String, details: Hash)
          expect(response).to have_http_status(:bad_request)
          expect(parsed_response_body[:message].to_s.downcase).to include("status")
        end
      end

      context "when updating status back to active" do
        let(:reservation) { create(:reservation, status: :cancelled) }
        let(:status) { "active" }

        it do
          expect { req }.to change { reservation.reload.status }.from("cancelled").to("active")
          expect(response).to have_http_status(:ok)
          expect(parsed_response_body[:item]).to include(id: reservation.id, status: "active")
        end
      end

      context "when status has uppercase letters and spaces" do
        let(:status) { " No Show " }

        it "normalizes it" do
          expect { req }.to change { reservation.reload.status }.from("active").to("noshow")
          expect(response).to have_http_status(:ok)
        end
      end

      context "when providing other params" do
        it "updates only the status" do
          expect do
            patch :update_status, params: { id: reservation.id, status:, fullname: "Anne Marie" }
          end.not_to(change { reservation.reload.fullname })
          expect(reservation.status).to eq("arrived")
          expect(response).to have_http_status(:ok)
        end
      end

      context "when status does not exist" do
        let(:status) { "whatever" }

        it "returns 400 and does not update the reservation" do
          expect { req }.not_to(change { reservation.reload.attributes })
          expect(response).to have_http_status(:bad_request)
          expect(parsed_response_body).to include(message: I18n.t("invalid_status"), details: {})
        end
      end

      context "when the reservation is deleted" do
        subject { response }

        let(:reservation) { create(:reservation, status: :deleted) }

        before { req }

        it_behaves_like NOT_FOUND

        it { expect(reservation.reload.status).to eq("deleted") }
      end

      # E.g. records saved before a validation was added.
      context "when the stored reservation is not valid" do
        let(:reservation) { build(:reservation, email: "not-an-email").tap { |r| r.save!(validate: false) } }

        it "returns 422 and does not update the status" do
          expect { req }.not_to(change { reservation.reload.status })
          expect(response).to have_http_status(:unprocessable_entity)
          expect(parsed_response_body).to include(message: String, details: Hash)
          expect(parsed_response_body[:details].keys).to contain_exactly("email")
        end
      end
    end
  end
end
