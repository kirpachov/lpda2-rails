# frozen_string_literal: true

require "rails_helper"

RSpec.describe V1::Admin::ReservationsController, type: :controller do
  include_context CONTROLLER_UTILS_CONTEXT
  include_context CONTROLLER_AUTHENTICATION_CONTEXT
  include_context TESTS_OPTIMIZATIONS_CONTEXT
  # include_context SIDEKIQ_INLINE_TESTING

  let(:instance) { described_class.new }

  let(:user) { create(:user) }

  describe "DELETE #destroy" do
    let(:reservation) { create(:reservation) }

    it { expect(instance).to respond_to(:destroy) }

    it {
      expect(described_class).to route(:delete, "/v1/admin/reservations/2").to(action: :destroy, id: "2", format: :json)
    }

    def req(id = reservation.id)
      delete :destroy, params: { id: }
    end

    context "when user is not authenticated" do
      before { req }

      it_behaves_like UNAUTHORIZED
    end

    context "(authenticated)" do
      before { authenticate_request }

      it do
        reservation
        expect { req(reservation.id) }.not_to change(Reservation, :count)
      end

      it do
        reservation
        expect { req(reservation.id) }.to change { Reservation.visible.count }.by(-1)
      end

      it do
        expect { req(reservation.id) }.to change { reservation.reload.status }.from(reservation.status).to("deleted")
      end

      it "returns 204 with an empty body" do
        req
        expect(response).to have_http_status(:no_content)
        expect(response.body).to be_blank
      end

      it "does not touch other reservations" do
        other = create(:reservation)
        expect { req }.not_to(change { other.reload.attributes })
      end

      %w[arrived noshow cancelled].each do |status|
        context "when reservation is #{status}" do
          let(:reservation) { create(:reservation, status:) }

          it "marks it as deleted" do
            expect { req }.to change { reservation.reload.status }.from(status).to("deleted")
            expect(response).to have_http_status(:no_content)
          end
        end
      end

      context "when reservation is already deleted" do
        subject { response }

        let(:reservation) { create(:reservation, status: :deleted) }

        before { req }

        it_behaves_like NOT_FOUND
      end

      # E.g. records saved before a validation was added.
      context "when the stored reservation is not valid" do
        let(:reservation) { build(:reservation, email: "not-an-email").tap { |r| r.save!(validate: false) } }

        it "returns 422 and does not delete it" do
          expect { req }.not_to(change { reservation.reload.status })
          expect(response).to have_http_status(:unprocessable_entity)
          expect(parsed_response_body).to include(message: String, details: Hash)
          expect(parsed_response_body[:details].keys).to contain_exactly("email")
        end
      end

      context "when trying to delete a non-existing reservation" do
        subject { response }

        before { req(999_999) }

        it_behaves_like NOT_FOUND
      end
    end
  end
end
