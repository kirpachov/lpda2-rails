# frozen_string_literal: true

# Export reservations in xlsx format. Returns the content of the file.
class ExportReservations < ActiveInteraction::Base
  HEADERS = %w[
    id fullname datetime children adults
    email phone table notes status secret
    created_at updated_at
    payment_hpp_url payment_value payment_status
  ].freeze

  interface :reservations, methods: %i[to_sql each], default: -> { Reservation.all }

  def execute
    XlsxFile.generate do |xlsx|
      xlsx.add_sheet("Prenotazioni") do |sheet|
        sheet << HEADERS
        reservations.includes(:payment).find_each { |reservation| sheet << row(reservation) }
      end
    end
  end

  private

  def row(reservation)
    payment = reservation.payment

    [
      reservation.id, reservation.fullname, format_time(reservation.datetime),
      reservation.children, reservation.adults,
      reservation.email, reservation.phone, reservation.table, reservation.notes, reservation.status, reservation.secret,
      format_time(reservation.created_at), format_time(reservation.updated_at),
      payment&.hpp_url, payment&.value, payment&.status
    ]
  end

  def format_time(time)
    I18n.l(time.in_time_zone(time_zone), format: "%e/%m/%Y %k:%M").strip
  end

  def time_zone
    @time_zone ||= Config.app[:restaurant_location_time_zone]
  end
end
