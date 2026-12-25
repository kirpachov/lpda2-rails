# frozen_string_literal: true

class ValidTimesGroupByTurn < ActiveInteraction::Base
  # people: Integer
  # How many people are trying to reserve. Optional.
  # Useful to understand if a TableType can be returned based on availability.
  # integer :people, default: 0
  interface :params, methods: %i[merge to_h], default: {}

  # PostgreSQL's integer upper limit: `people` is compared with integer columns.
  MAX_PEOPLE = 2_147_483_647

  validate do
    errors.add(:date, "is missing or invalid.") if date.blank?
  end

  validate do
    next if params[:people].blank?
    next if params[:people].is_a?(Integer) && params[:people].between?(0, MAX_PEOPLE)
    next if params[:people].is_a?(String) && params[:people].strip.match?(/\A\d{1,10}\z/) && people <= MAX_PEOPLE

    errors.add(:people, "is not a valid number of people.")
  end

  def execute
    ReservationTurn.visible.where(weekday: date.wday).includes(
      reservation_turn_messages: [:text_translations]
    ).map do |turn|
      process_turn(turn)
    end.flatten
  end

  private

  def process_turn(turn)
    turn.as_json.merge(
      valid_times: turn.valid_times(date: date.to_s),
      preorder_reservation_group: group_json(turn),
      messages: turn.reservation_turn_messages.active_at(date).map do |m|
        m.as_json(
          only: %i[id from_date to_date],
          methods: %i[message]
        )
      end
    )
  end

  # Will format PreorderReservationGroup's data.
  # Will returned data like this:
  # {
  #   messsage: String,
  #   table_type_to_preorder_reservation_groups: [
  #     {
  #       people_per_turn: Integer,
  #       price: Float,
  #       table_type: {
  #         name: String,
  #         description: String,
  #         images: [
  #           {
  #             id: Integer,
  #             filename: String,
  #             status: String,
  #             ...
  #             url: String
  #           }
  #         ]
  #       }
  #     }
  #   ]
  # }
  def group_json(turn)
    item = turn.preorder_reservation_groups(date:, people:).active_now.first
    return nil if item.nil?

    table_type_to_preorder_reservation_groups = item.table_type_to_preorder_reservation_groups.includes(table_type: [
                                                                                                          :text_translations, { images: [:attached_image_blob] }
                                                                                                        ]).map do |join|
      free_seats = AvailableSeatsForReservationTurnAndPgroup.run!(
        reservation_turn: turn,
        pgroup: item,
        table_type: join.table_type,
        datetime: date
      )
      next nil unless join.table_type.status.to_s == "active"
      next nil unless free_seats.positive?
      next nil if people.present? && free_seats < people

      join.as_json(
        only: %i[people_per_turn price table_type_id]
      ).merge(
        table_type: join.table_type.public_json
      )
    end.filter(&:present?)

    item.as_json(
      methods: %i[message]
    ).merge(
      table_type_to_preorder_reservation_groups:
    )
  end

  # Number of people as Integer, nil when not provided.
  def people
    return @people if defined?(@people)

    @people = params[:people].blank? ? nil : params[:people].to_s.strip.to_i
  end

  def date
    return @date if defined?(@date)
    return @date = nil if params[:date].blank? || !params[:date].is_a?(String)

    @date ||= Date.parse(params[:date])
  rescue Date::Error => e
    @date = nil
    errors.add(:date, e)
  end
end
