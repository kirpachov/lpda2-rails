# frozen_string_literal: true

class ValidDatesForReservation < ActiveInteraction::Base
  # The public form asks one month at a time.
  MAX_DAYS = 366

  interface :params, methods: %i[[] each]

  def execute
    from_date = params[:from_date].present? ? Date.parse(params[:from_date].to_s) : Time.zone.now.to_date
    to_date = params[:to_date].present? ? Date.parse(params[:to_date].to_s) : (Time.zone.now.to_date + 30.days)

    # If from_date is in the past, set it to today
    from_date = Time.zone.now.to_date if from_date < Time.zone.now.to_date

    # Zero means "no limit", as in ReservationTurnValidTimes and PublicCreateReservation.
    max_days = Setting[:reservation_max_days_in_advance].to_i
    to_date = [to_date, Time.zone.now.to_date + max_days.days].min if max_days.positive?

    # Anybody can call this with any range: never check more than MAX_DAYS days for each request.
    to_date = [to_date, from_date + MAX_DAYS.days].min

    dates = []

    while from_date <= to_date
      date = from_date
      from_date += 1.day

      items = ReservationTurn.all.where(weekday: date.wday).map do |turn|
        turn.valid_times(date: date.to_s)
      end

      dates << date.strftime("%Y-%m-%d") if items.flatten.any?
    end

    dates
  end
end
