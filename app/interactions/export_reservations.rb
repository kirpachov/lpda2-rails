# frozen_string_literal: true

# Export reservations in xlsx format. Returns the content of the file.
class ExportReservations < ActiveInteraction::Base
  HEADERS = %w[
    id fullname datetime children adults
    email phone table notes status secret
    created_at updated_at
    payment_hpp_url payment_value payment_status
  ].freeze

  COLUMNS = %i[
    id fullname datetime children adults
    email phone table notes status secret
    created_at updated_at
  ].freeze

  interface :reservations, methods: %i[to_sql each], default: -> { Reservation.all }

  # Reads plain values with `pluck` since instantiating thousands of records is slow,
  # especially in development where Bullet keeps track of each one of them.
  def execute
    XlsxFile.generate do |xlsx|
      xlsx.add_sheet("Prenotazioni") do |sheet|
        sheet << HEADERS

        reservations.reorder(:id).pluck(*COLUMNS).each do |id, *values|
          sheet << [id, *values.map { |value| format_value(value) }, *payments[id]]
        end
      end
    end
  end

  private

  # @return [Hash] reservation id => values for the payment_* columns.
  def payments
    @payments ||= ReservationPayment
                  .where(reservation_id: reservations.reorder(nil).select(:id))
                  .pluck(:reservation_id, :hpp_url, :value, :status)
                  .to_h { |reservation_id, *values| [reservation_id, values] }
  end

  def format_value(value)
    return value unless value.is_a?(Time)

    I18n.l(value.in_time_zone(time_zone), format: "%e/%m/%Y %k:%M").strip
  end

  def time_zone
    @time_zone ||= Config.app[:restaurant_location_time_zone]
  end
end
