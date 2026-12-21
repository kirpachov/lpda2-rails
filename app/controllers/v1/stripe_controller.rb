# frozen_string_literal: true

module V1
  # Will manage /v1/stripe routes
  class StripeController < ApplicationController
    skip_before_action :authenticate_user, only: %i[receive_event]

    # Webhook for receiving events in real-time
    # POST /v1/stripe/receive_event
    # https://docs.stripe.com/api/webhook_endpoints?api-version=2025-06-30.basil
    def receive_event
      # SECURITY: no full headers in logs (may contain cookies / tokens if someone calls this from a browser).
      Rails.logger.warn "StripeController#receive_event: #{params.inspect}"
      # Note: the event is not trusted as-is: Stripe::ReceiveEvent re-fetches it from the Stripe API by id,
      # so a forged body can't change a payment. Verifying the `Stripe-Signature` header with the webhook
      # secret (Stripe::Webhook.construct_event) would additionally avoid the API round trip for junk requests.

      call = Stripe::ReceiveEvent.run(request:)

      return render_error(message: call.errors.full_messages.join(",")) if call.errors.any? || call.invalid?

      # SECURITY: don't echo the request params back (anyone can call this endpoint).
      render json: {
        status: "ok",
        event_id: call.event.id
      }
    end
  end
end
