# frozen_string_literal: true

module V1
  # Managing public endpoints under /v1/reservations*
  class ReservationsController < ApplicationController # rubocop:disable Metrics/ClassLength
    before_action :find_item, only: %i[show cancel feedback]
    before_action :find_next_and_active_reservation, only: %i[do_payment resend_confirmation_email]
    skip_before_action :authenticate_user

    # GET /v1/reservations/:secret
    # provide reload_payment=true if you want the payment to be reloaded
    def show
      if action_name == "show"
        @item.payment.fetch_status! if @item.payment&.todo? && params[:reload_payment].to_s.downcase.strip == "true"

        @item.deliver_confirmation_email_if_never_delivered_and_confirmed
      end

      render json: {
        item: full_json(@item)
      }
    end

    # GET /v1/reservations/:secret/do_payment
    def do_payment
      return item_not_found if @item.payment.blank?

      if (@item.payment.paid? || @item.payment.authorized?) && @item.payment.success_url.present?
        Log::ReservationEvent.create!(reservation: @item, event_type: "redirect_payment_success")
        return redirect_to @item.payment.success_url, allow_other_host: true
      end

      if @item.payment.html.present?
        Log::ReservationEvent.create!(reservation: @item, event_type: "do_payment")
        return render plain: @item.payment.clean_html, content_type: "text/html"
      end

      if @item.payment.hpp_url.present?
        Log::ReservationEvent.create!(reservation: @item, event_type: "do_payment")
        return redirect_to @item.payment.hpp_url, allow_other_host: true
      end

      raise "Don't know how to render payment for reservation"
    end

    def create
      call = PublicCreateReservation.run(params: params.permit!.to_h)

      unless call.valid?
        return render_error(status: 422, details: call.errors.full_json,
                            message: call.errors.full_messages.join(", "))
      end

      # SECURITY: `httponly` (the old `http_only` key is ignored by Rails, so the cookie was readable from JS),
      # and `secure` like the other cookies, so the reservation secret is never sent over plain HTTP in production.
      cookies[Reservation::PUBLIC_CREATE_COOKIE] = {
        value: call.result.secret,
        expires: 90.days.from_now,
        httponly: true,
        secure: Config.all[:cookie_secure]
      }

      @item = call.result.reload

      show
    end

    def resend_confirmation_email
      @item.deliver_confirmation_email_later

      render json: { success: true }
    end

    # GET /v1/reservations/valid_times
    # @deprecated
    def valid_times
      call = ValidTimesGroupByTurn.run(params:)
      if call.errors.any? || call.invalid?
        return render_error(status: 400,
                            message: call.errors.full_messages.join(", "))
      end

      render json: call.result
    end

    # GET /v1/reservations/datetime_requires_payment
    # Check if for a given date/time/people count a payment is required, and if any table_types are available
    # for the reservation group.
    #
    # @param date [String] Date in YYYY-MM-DD format
    # @param time [String] Time in HH:MM format
    # @param people [Integer] Number of people
    #
    # @return [Hash] Reservation group with payment and table types information
    # Response example:
    # {
    #  "preorder_reservation_group": {
    #  "id": 1,
    #  "payment_value": 100.0,
    #  "table_types": [ { id: 1, name: "Table type 1" } ]
    #  }
    # }
    def datetime_requires_payment
      call = DateTimeRequiresPayment.run(date: params[:date], time: params[:time], people: params[:people])

      if call.errors.any? || call.invalid?
        return render_error(status: 400,
                            message: call.errors.full_messages.join(", "))
      end

      return render json: { preorder_reservation_group: nil } if call.group.nil?

      render json: {
        preorder_reservation_group: call.group.as_json.merge(
          message: call.group.message,
          table_type_to_preorder_reservation_groups: call.tables.includes(table_type: [
                                                                                                                      :text_translations, { images: [:attached_image_blob] }
                                                                                                                    ]).map do |tt|
                                                       tt.as_json.merge(
                                                         table_type: tt.table_type.as_json.merge(
                                                           name: tt.table_type.name,
                                                           description: tt.table_type.description,
                                                           translations: tt.table_type.translations_json,
                                                           images: tt.table_type.images.map(&:full_json)
                                                         )
                                                       )
                                                     end
        )
      }
    end

    # GET
    # /v1/reservations/valid_dates?from_date=2025-03-01&to_date=2025-03-31
    def valid_dates
      dates = cache_action_response do
        ValidDatesForReservation.run!(params: params.permit!.to_h)
      end

      render json: dates
    end

    def cancel
      call = PublicCancelReservation.run(reservation: @item)

      return render_unprocessable_entity(call) unless call.errors.empty? && call.valid?

      @item.reload

      show
    end

    # GET /v1/reservations/:secret/feedback
    # Called from the call-to-action link in the feedback email.
    # Tracks that the user opened it, then redirects to the URL admins configured for feedback.
    def feedback
      Log::ReservationEvent.create!(reservation: @item, event_type: "open_feedback_url")
      @item.update!(fb_open_at: Time.zone.now)

      if Setting[:feedback_url].blank?
        redirect_to Config.hash[:frontend_base_url], allow_other_host: true
        return
      end

      redirect_to Setting[:feedback_url], allow_other_host: true
    end

    private

    def item_not_found
      render_error(status: 404,
                   message: I18n.t("record_not_found", model: Reservation,
                                                       id: params[:secret].inspect))
    end

    def find_item
      @item = ::Reservation.visible.public_visible.where(secret: params[:secret]).first
      return unless @item.nil?

      item_not_found
    end

    def find_next_and_active_reservation
      @item = ::Reservation.visible.where(secret: params[:secret]).active.next.first
      return unless @item.nil?

      item_not_found
    end

    def full_json(item)
      item.as_json(
        only: %i[id fullname datetime children adults email phone notes secret created_at updated_at]
      ).merge(
        payment: item.payment&.public_json
      )
    end
  end
end
