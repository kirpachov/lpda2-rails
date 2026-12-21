# frozen_string_literal: true

module V1
  # After the user is sent to the NEXI payment page, NEXI will send a POST request to this endpoint to let us know the outcome of the payment.
  class NexiController < ApplicationController
    skip_before_action :authenticate_user, only: %i[receive_order_outcome]

    # POST /v1/nexi/receive_order_outcome
    # Will manage the outcome of the payment, in
    # application/x-www-form-urlencoded format.
    # https://ecommerce.nexi.it/specifiche-tecniche/codicebase/esito.html
    #
    # SECURITY: DISABLED. Nexi is not used anymore, and this endpoint was unauthenticated: it trusted `esito=OK` and
    # `codTrans` from the request body without verifying the `mac` that Nexi sends. Anyone knowing a codTrans (the
    # customer sees their own during checkout) could mark a payment as paid without paying.
    # If Nexi is ever needed again, verify the MAC before processing, e.g.:
    #   expected = Digest::SHA1.hexdigest("codTrans=#{p[:codTrans]}esito=#{p[:esito]}importo=#{p[:importo]}" \
    #     "divisa=#{p[:divisa]}data=#{p[:data]}orario=#{p[:orario]}codAut=#{p[:codAut]}#{mac_key}")
    #   return head(:forbidden) unless ActiveSupport::SecurityUtils.secure_compare(expected, p[:mac].to_s.downcase)
    # https://ecommerce.nexi.it/specifiche-tecniche/codicebase/esito.html
    def receive_order_outcome
      Rails.logger.warn "NexiController#receive_order_outcome called but Nexi is disabled. params: #{params.inspect}"

      render json: { status: "disabled" }, status: :gone

      # Rails.logger.warn "NexiController#receive_order_outcome: #{params.inspect}, headers: #{request.headers.inspect}"
      # Nexi::ReceiveOrderOutcome.run!(request:)
      #
      # render json: {
      #   status: "ok"
      # }
    end
  end
end
