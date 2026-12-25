# frozen_string_literal: true

require "rails_helper"

RSpec.context "GET /v2/reservations/valid_times", type: :request do
  let(:date) { Time.zone.now.to_date.to_s }
  let(:params) { { date: } }

  let(:default_headers) { {} }
  let(:headers) { default_headers }

  def req(provided_params = params)
    get "/v2/reservations/valid_times", params: provided_params, headers:
  end

  context "when a preorder reservation group has min_people" do
    let(:group) do
      create(:preorder_reservation_group, min_people: 5).tap do |g|
        I18n.available_locales.each do |loc|
          Mobility.with_locale(loc) do
            g.update!(message: "[#{loc}] Please, pay in advance")
          end
        end
      end
    end

    let(:turn) do
      create(:reservation_turn, starts_at: "12:00", ends_at: "15:00", weekday: Time.now.wday)
    end

    before do
      PreorderReservationDate.create!(
        reservation_turn: turn,
        group:,
        date: Time.zone.now
      )

      travel_to Time.zone.now.beginning_of_day do
        req(date: Time.zone.now.to_date.to_s, people:)
      end
    end

    context "when not providing people, will match" do
      let(:people) { nil }

      it do
        expect(response).to have_http_status(:ok)
        expect(json).not_to include(message: String)
      end

      it do
        item = json[:turns].find { |j| j["starts_at"].include?("12:00") }
        expect(item).to include("preorder_reservation_group" => Hash)
        expect(item["preorder_reservation_group"]).to include("id" => group.id, "payment_value" => group.payment_value,
                                                              "preorder_type" => group.preorder_type, "message" => String)
        expect(item["preorder_reservation_group"]["message"]).to include("Please, pay in advance")
      end
    end

    context "when not providing less people, won't match" do
      let(:people) { [1, 2, 3, 4].sample }

      it do
        expect(response).to have_http_status(:ok)
        expect(json).not_to include(message: String)
      end

      it do
        item = json[:turns].find { |j| j["starts_at"].include?("12:00") }
        expect(item["preorder_reservation_group"]).to be_nil
      end
    end

    context "when not providing more people, will match" do
      let(:people) { [5, 6, 10].sample }

      it do
        expect(response).to have_http_status(:ok)
        expect(json).not_to include(message: String)
      end

      it do
        item = json[:turns].find { |j| j["starts_at"].include?("12:00") }
        expect(item).to include("preorder_reservation_group" => Hash)
        expect(item["preorder_reservation_group"]).to include("id" => group.id, "payment_value" => group.payment_value,
                                                              "preorder_type" => group.preorder_type, "message" => String)
        expect(item["preorder_reservation_group"]["message"]).to include("Please, pay in advance")
      end
    end
  end

  context "when there are no turns" do
    before do
      ReservationTurn.delete_all
      req
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
      expect(json[:turns]).to eq []
    end
  end

  context "when two groups have same turn different dates, will check the provided date (issue noticed in production)" do
    let(:turns) do
      [
        create(:reservation_turn, name: "Cena 1", starts_at: "17:00", ends_at: "19:00", weekday: 6),
        create(:reservation_turn, name: "Cena 2", starts_at: "19:01", ends_at: "21:00", weekday: 6)
      ]
    end

    let(:deluxe) do
      create(:preorder_reservation_group, payment_value: 100, title: "Deluxe").tap do |g|
        create(:preorder_reservation_date, reservation_turn: turns[0], group: g, date: Date.parse("2025-05-10"))
      end
    end

    let(:pasqua) do
      create(:preorder_reservation_group, payment_value: 5, title: "Pasqua").tap do |g|
        create(:preorder_reservation_date, reservation_turn: turns[0], group: g, date: Date.parse("2025-05-3"))
      end
    end

    let(:json_cena1) do
      json["turns"].find { |j| j["starts_at"] == "2000-01-01T17:00:00.000Z" }
    end

    let(:json_cena2) do
      json["turns"].find { |j| j["starts_at"] == "2000-01-01T19:01:00.000Z" }
    end

    before do
      turns

      # NOTE: if we invert the order of creation, we will have a different result
      pasqua
      deluxe

      travel_to Time.zone.parse("2025-04-28 16:00") do
        req(date: "2025-5-10")
      end
    end

    it "result should not depend on order" do
      expect(json_cena1["preorder_reservation_group"]).to be_a(Hash).and(include("id" => deluxe.id,
                                                                                 "payment_value" => 100))
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json_cena1).to be_a(Hash)
      expect(json_cena2).to be_a(Hash)
      expect(json_cena2["preorder_reservation_group"]).to be_nil
      expect(json["turns"].length).to eq(2)
    end
  end

  context "when there are turns but there are also holidays" do
    before do
      ReservationTurn.create!(
        name: "Day",
        weekday: Time.zone.now.wday,
        starts_at: "12:00",
        ends_at: "13:00",
        step: 10
      )
    end

    context "when got holidays on all weekdays but they are expired (to_timestamp is in the past): should see all times available" do
      before do
        (0..6).to_a.each do |weekday|
          create(:holiday,
                 from_timestamp: 4.days.ago,
                 to_timestamp: 2.days.ago,
                 weekday:,
                 weekly_from: "00:00",
                 weekly_to: "23:59")
        end

        travel_to Time.zone.now.beginning_of_day do
          req(date: Time.zone.now.to_date.to_s)
        end
      end

      it do
        expect(Holiday.all.count).to eq(7)
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
        expect(json[:turns].dig(0, "valid_times")).to match_array(%w[12:00 12:10 12:20 12:30 12:40 12:50 13:00])
      end
    end

    context "when got holidays on all weekdays but they are not active yet (from_timestamp is in the future)" do
      before do
        (0..6).to_a.each do |weekday|
          create(:holiday,
                 from_timestamp: 20.days.from_now,
                 to_timestamp: nil,
                 weekday:,
                 weekly_from: "00:00",
                 weekly_to: "23:59")
        end

        travel_to Time.zone.now.beginning_of_day do
          req(date: Time.zone.now.to_date.to_s)
        end
      end

      it do
        expect(Holiday.all.count).to eq(7)
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
        expect(json[:turns].dig(0, "valid_times")).to match_array(%w[12:00 12:10 12:20 12:30 12:40 12:50 13:00])
      end
    end

    context "when got one weekly holiday for the whole day" do
      before do
        create(:holiday, from_timestamp: 10.days.ago, to_timestamp: [10.days.from_now, nil].sample, weekday: Time.zone.now.wday,
                         weekly_from: ["00:00", "01:00"].sample, weekly_to: ["15:00", "19:00", "23:59"].sample).tap do |h|
          h.assign_translation("message", en: "overlapping with only the turn", it: "qualche stringa a caso....")
          h.save!
        end

        travel_to Time.zone.now.beginning_of_day do
          req(date: Time.zone.now.to_date.to_s)
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
        expect(json[:turns].dig(0, "valid_times")).to be_empty
        expect(json[:holidays].count).to eq(1)
        expect(json.dig(:holidays, 0, :message)).to eq("overlapping with only the turn")
      end

      [
        "it"
      ].each do |v|
        context "if making request with header accept-language: #{v.inspect}" do
          let(:headers) { default_headers.merge("Accept-Language" => v) }

          before do
            travel_to Time.zone.now.beginning_of_day do
              req(date: Time.zone.now.to_date.to_s)
            end
          end

          it do
            expect(json[:holidays].count).to eq(1)
            expect(json.dig(:holidays, 0, :message)).to eq("qualche stringa a caso....")
          end
        end
      end
    end

    context "when got one weekly holiday overlapping with the only turn" do
      before do
        # Ignored because to_timestamp < now
        create(:holiday, from_timestamp: 10.days.ago, to_timestamp: 10.days.ago, weekday: Time.zone.now.wday,
                         weekly_from: "12:30", weekly_to: ["15:00", "16:00", "23:59"].sample)

        # Ignored because other wday
        create(:holiday, from_timestamp: 10.days.ago, to_timestamp: [1.day.from_now, 10.days.from_now, nil].sample,
                         weekday: (Time.zone.now.wday + 1) % 6, weekly_from: "12:30", weekly_to: ["15:00", "16:00", "23:59"].sample)
        create(:holiday, from_timestamp: 10.days.ago, to_timestamp: [1.day.from_now, 10.days.from_now, nil].sample,
                         weekday: (Time.zone.now.wday - 1) % 6, weekly_from: "12:30", weekly_to: ["15:00", "16:00", "23:59"].sample)

        create(:holiday, from_timestamp: 10.days.ago, to_timestamp: [10.days.from_now, nil].sample, weekday: Time.zone.now.wday,
                         weekly_from: "12:30", weekly_to: ["15:00", "16:00", "23:59"].sample).tap do |h|
          h.assign_translation("message", en: "overlapping with only the turn", it: "qualche stringa a caso....")
          h.save!
        end

        travel_to Time.zone.now.beginning_of_day do
          req(date: Time.zone.now.to_date.to_s)
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
        expect(json[:turns].dig(0, "valid_times")).to match_array(%w[12:00 12:10 12:20])
        expect(json[:holidays].count).to eq(1)
        expect(json.dig(:holidays, 0, :message)).to eq("overlapping with only the turn")
      end

      [
        "it"
      ].each do |v|
        context "if making request with header accept-language: #{v.inspect}" do
          let(:headers) { default_headers.merge("Accept-Language" => v) }

          before do
            travel_to Time.zone.now.beginning_of_day do
              req(date: Time.zone.now.to_date.to_s)
            end
          end

          it do
            expect(json[:holidays].count).to eq(1)
            expect(json.dig(:holidays, 0, :message)).to eq("qualche stringa a caso....")
          end
        end
      end
    end

    context "when got a weekly holiday covering entirely the turn" do
      before do
        create(:holiday, from_timestamp: 10.days.ago, to_timestamp: 10.days.from_now, weekday: Time.zone.now.wday,
                         weekly_from: "11:00", weekly_to: "15:00").tap do |h|
          h.assign_translation("message", it: "settimanale", en: "weekly holiday, mario")
          h.save!
        end

        travel_to Time.zone.now.beginning_of_day do
          req(date: Time.zone.now.to_date.to_s)
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
        expect(json[:turns].length).to eq(1)
        expect(json[:turns].dig(0, "valid_times")).to eq([])
        expect(json[:holidays].count).to eq 1
        expect(json.dig(:holidays, 0, :message)).to eq("weekly holiday, mario")
      end
    end

    context "when got a holiday during many days" do
      before do
        create(:holiday, from_timestamp: 1.day.ago, to_timestamp: 1.day.from_now).tap do |h|
          h.assign_translation("message", it: "ciao mario", en: "hello mario")
          h.save!
        end

        travel_to Time.zone.now.beginning_of_day do
          req(date: Time.zone.now.to_date.to_s)
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
        expect(json[:turns].length).to eq(1)
        expect(json[:turns].dig(0, "valid_times")).to eq([])
        expect(json[:holidays].count).to eq 1
        expect(json.dig(:holidays, 0, :message)).to eq("hello mario")
      end
    end
  end

  context "when there are turns: one turn for each day" do
    subject { response }

    before do
      (0..6).each do |weekday|
        ReservationTurn.create!(name: "Day", weekday:, starts_at: "12:00", ends_at: "14:00", step: 30)
      end

      travel_to Time.zone.now.beginning_of_day do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      is_expected.to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
    end

    it {
      expect(json[:turns]).to all(include("id" => Integer, "starts_at" => String, "ends_at" => String, "weekday" => Integer,
                                          "step" => Integer))
    }

    it do
      expect(json[:turns]).to all(include("valid_times" => %w[12:00 12:30 13:00 13:30 14:00]))
      expect(json[:turns].count).to eq 1
    end
  end

  context "when there are turns: two turns for each day" do
    subject { response }

    before do
      (0..6).each do |weekday|
        ReservationTurn.create!(name: "Lunch", weekday:, starts_at: "12:00", ends_at: "14:00", step: 30)
        ReservationTurn.create!(name: "Dinner1", weekday:, starts_at: "16:00", ends_at: "18:00", step: 30)
      end

      travel_to Time.zone.now.beginning_of_day do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      is_expected.to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
    end

    it {
      expect(json[:turns]).to all(include("id" => Integer, "starts_at" => String, "ends_at" => String, "weekday" => Integer,
                                          "step" => Integer))
    }

    it { expect(json[:turns].count).to eq 2 }

    it {
      expect(json[:turns].map do |j|
               j["valid_times"]
             end.flatten).to match_array(%w[12:00 12:30 13:00 13:30 14:00 16:00 16:30 17:00 17:30 18:00])
    }
  end

  context "when date is today should return only turns from now on" do
    before do
      ReservationTurn.create!(name: "Lunch", weekday: 5, starts_at: "12:00", ends_at: "14:00", step: 30)
      ReservationTurn.create!(name: "Dinner1", weekday: 5, starts_at: "16:00", ends_at: "18:00", step: 30)
    end

    context "when it's 11:00" do
      before do
        travel_to Time.zone.parse("2021-01-01 11:00") do
          req(date: "2021-01-01")
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
      end

      it {
        expect(json[:turns].map do |j|
                 j["valid_times"]
               end.flatten).to match_array(%w[12:00 12:30 13:00 13:30 14:00 16:00 16:30 17:00 17:30 18:00])
      }
    end

    context "when it's 12:00" do
      before do
        travel_to Time.zone.parse("2021-01-01 12:00") do
          req(date: "2021-01-01")
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
      end

      it {
        expect(json[:turns].map do |j|
                 j["valid_times"]
               end.flatten).to match_array(%w[12:30 13:00 13:30 14:00 16:00 16:30 17:00 17:30 18:00])
      }
    end

    context "when it's 15:00" do
      before do
        travel_to Time.zone.parse("2021-01-01 15:00") do
          req(date: "2021-01-01")
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json[:turns]).not_to include(message: String)
      end

      it {
        expect(json[:turns].map do |j|
                 j["valid_times"]
               end.flatten).to match_array(%w[16:00 16:30 17:00 17:30 18:00])
      }
    end
  end

  context "when turn requires payment on specific date" do
    let(:group) do
      create(:preorder_reservation_group).tap do |g|
        I18n.available_locales.each do |loc|
          Mobility.with_locale(loc) do
            g.update!(message: "[#{loc}] Please, pay in advance")
          end
        end
      end
    end

    let(:turn) do
      create(:reservation_turn, starts_at: "12:00", ends_at: "15:00", weekday: Time.now.wday)
    end

    before do
      PreorderReservationDate.create!(
        reservation_turn: turn,
        group:,
        date: Time.zone.now
      )

      travel_to Time.zone.now.beginning_of_day do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
    end

    it do
      item = json[:turns].find { |j| j["starts_at"].include?("12:00") }
      expect(item).to include("preorder_reservation_group" => Hash)
      expect(item["preorder_reservation_group"]).to include("id" => group.id, "payment_value" => group.payment_value,
                                                            "preorder_type" => group.preorder_type, "message" => String)
      expect(item["preorder_reservation_group"]["message"]).to include("Please, pay in advance")
    end
  end

  context "when turn always requires payment" do
    let(:group) { create(:preorder_reservation_group) }

    before do
      I18n.available_locales.each do |loc|
        Mobility.with_locale(loc) do
          group.update!(message: "[#{loc}] Please, pay in advance")
        end
      end

      group.turns = [
        ReservationTurn.create!(name: "Day", weekday: Time.now.wday, starts_at: "12:00", ends_at: "14:00", step: 30)
      ]

      ReservationTurn.create!(name: "Night", weekday: Time.now.wday, starts_at: "19:00", ends_at: "21:00", step: 30)

      travel_to Time.zone.now.beginning_of_day do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
    end

    it do
      item = json[:turns].find { |j| j["starts_at"].include?("12:00") }
      expect(item).to include("preorder_reservation_group" => Hash)
      expect(item["preorder_reservation_group"]).to include("id" => group.id, "payment_value" => group.payment_value,
                                                            "preorder_type" => group.preorder_type, "message" => String)
      expect(item["preorder_reservation_group"]["message"]).to include("Please, pay in advance")
    end
  end

  # Many scenarios:
  # We'll have only one TableType and only one ReservationTurn.
  # people_per_turn is the number of people can reserve a specific TableType
  # new_reservation_size is the number of people that are trying to reserve a TableType right now
  # existing_reservations is the number of people that already reserved a TableType
  [
    {
      people_per_turn: 10,
      new_reservation_size: nil,
      existing_reservations: [{ time: "19:00", adults: 10 }]
    },

    {
      people_per_turn: Random.rand(10..11),
      new_reservation_size: Random.rand(2..10),
      existing_reservations: [{ time: "19:00", adults: 10 }]
    },

    {
      people_per_turn: 11,
      new_reservation_size: 2,
      small_enough: 1,
      existing_reservations: [{ time: "19:00", adults: 10 }]
    },

    {
      people_per_turn: 10,
      new_reservation_size: 6,
      small_enough: 5,
      existing_reservations: [{ time: "19:00", adults: 5 }]
    },

    {
      people_per_turn: 10,
      new_reservation_size: 3,
      small_enough: 2,
      existing_reservations: [{
        time: "19:00", adults: 2
      },
                              { time: "19:30", adults: 2 },
                              { time: "20:00", adults: 2 },
                              { time: "20:30", adults: 1 },
                              { time: "21:00", adults: 1 },

                              # Won't be counted as outside of the dinner turn
                              { time: "21:10", adults: 10 },
                              { time: "10:10", adults: 10 }]
    }
  ].each do |scenario|
    context "when turn has table_types but they are already full (all seats are taken) (scenario=#{scenario.inspect})" do
      subject(:turn) { json[:turns].find { |j| j["starts_at"].include?("19:00") } }

      let(:date) { Time.zone.now.to_date.to_s }

      let(:table_type) { create(:table_type, :with_image) }
      let(:dinner) do
        ReservationTurn.create!(name: "Night", weekday: Time.zone.now.wday, starts_at: "19:00", ends_at: "21:00",
                                step: 30)
      end

      let(:lunch) do
        ReservationTurn.create!(name: "lunch", weekday: Time.zone.now.wday, starts_at: "10:00", ends_at: "14:00",
                                step: 30)
      end

      let!(:group) do
        create(:preorder_reservation_group).tap do |grp|
          grp.add_table_type(table_type:, people_per_turn: scenario[:people_per_turn], price: 4)
          grp.turns = [[dinner, lunch], [dinner]].sample
        end
      end

      let(:people) do
        scenario[:new_reservation_size]
      end

      before do
        scenario[:existing_reservations].each do |res|
          create(:reservation, table_type:, adults: res[:adults], children: 0,
                               datetime: DateTime.parse("#{date} #{res[:time]}"))

          # expect(reservation.table_type).to eq(table_type)
          # expect(reservation.reservation_turn).to eq(dinner)
        end

        # Creating some "noise" reservations. Theese should not be considered.
        Random.rand(0..3).times do
          create(:reservation, status: %w[active arrived deleted noshow cancelled].sample, table_type:, adults: Random.rand(1..10), children: 0, datetime: DateTime.parse("#{date} #{
            Random.rand(10..14)
          }:00"))
        end

        travel_to Time.zone.now.beginning_of_day do
          req(date: Time.zone.now.to_date.to_s, people:)
        end
      end

      it do
        expect(response).to have_http_status(:ok)
        expect(json).not_to include(message: String)
        expect(json).to include(turns: Array)
        expect(json[:turns]).not_to be_empty
        expect(json[:turns][0]).to include(preorder_reservation_group: Hash)
      end

      it do
        expect(turn.dig("preorder_reservation_group", "table_type_to_preorder_reservation_groups")).to be_empty
      end

      if scenario[:small_enough]
        context "when requested number of people is small enough" do
          let(:people) { scenario[:small_enough] }

          it do
            expect(response).to have_http_status(:ok)
            expect(json).not_to include(message: String)
            expect(json).to include(turns: Array)
            expect(json[:turns]).not_to be_empty
            expect(json[:turns][0]).to include(preorder_reservation_group: Hash)
          end

          it do
            expect(turn.dig("preorder_reservation_group", "table_type_to_preorder_reservation_groups")).not_to be_empty
          end
        end
      end
    end
  end

  context "when turn has table_types associated, the active ones should be returned" do
    subject(:turn) { json[:turns].find { |j| j["starts_at"].include?("12:00") } }

    let(:inactive_table_type) { create(:table_type, :with_image, status: :inactive) }
    let(:not_associated_table_type) { create(:table_type, :with_image) }
    let(:table_type) { create(:table_type, :with_image) }
    let(:turns) do
      [
        ReservationTurn.create!(name: "Day", weekday: Time.now.wday, starts_at: "12:00", ends_at: "14:00", step: 30),
        ReservationTurn.create!(name: "Night", weekday: Time.now.wday, starts_at: "19:00", ends_at: "21:00", step: 30)
      ]
    end

    let!(:group) do
      create(:preorder_reservation_group).tap do |grp|
        grp.add_table_type(table_type: inactive_table_type, people_per_turn: 12, price: 3)
        grp.add_table_type(table_type:, people_per_turn: 10, price: 4)
        grp.turns = [turns[0]]
      end
    end

    before do
      travel_to Time.zone.now.beginning_of_day do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json).not_to include(message: String)
      expect(turn).to include("preorder_reservation_group" => Hash)
    end

    it do
      expect(turn["preorder_reservation_group"]).to include(
        "id" => group.id,
        "payment_value" => group.payment_value,
        "preorder_type" => group.preorder_type,
        "table_type_to_preorder_reservation_groups" => Array
      )
    end

    it do
      expect(turn.dig("preorder_reservation_group",
                      "table_type_to_preorder_reservation_groups")).to be_a(Array).and(all(include(
                                                                                             "table_type" => Hash,
                                                                                             "table_type_id" => Integer,
                                                                                             "price" => Float,
                                                                                             "people_per_turn" => Integer
                                                                                           )))
    end

    it do
      expect(turn.dig("preorder_reservation_group", "table_type_to_preorder_reservation_groups").length).to eq(1)
    end

    it do
      expect(turn.dig("preorder_reservation_group",
                      "table_type_to_preorder_reservation_groups").pluck(:price)).to contain_exactly(4)
    end

    it do
      expect(turn.dig("preorder_reservation_group",
                      "table_type_to_preorder_reservation_groups").pluck(:people_per_turn)).to contain_exactly(10)
    end

    it do
      expect(turn.dig("preorder_reservation_group",
                      "table_type_to_preorder_reservation_groups").pluck(:table_type)).to all(include(
                                                                                                name: String,
                                                                                                description: String,
                                                                                                images: Array
                                                                                              ))
    end

    it do
      expect(turn.dig("preorder_reservation_group",
                      "table_type_to_preorder_reservation_groups").pluck(:table_type).sample.keys.map(&:to_s) & ["notes"]).to be_empty
    end

    it do
      expect(turn.dig("preorder_reservation_group",
                      "table_type_to_preorder_reservation_groups").pluck(:table_type).flatten.pluck(:images).flatten).to all(include(
                                                                                                                               "url" => String
                                                                                                                             ))
    end
  end

  context "when turn has an associated PreorderReservationGroup but it has status 'inactive'" do
    let(:group) { create(:preorder_reservation_group, status: :inactive) }

    before do
      I18n.available_locales.each do |loc|
        Mobility.with_locale(loc) do
          group.update!(message: "[#{loc}] Please, pay in advance")
        end
      end

      group.turns = [
        ReservationTurn.create!(name: "Day", weekday: Time.now.wday, starts_at: "12:00", ends_at: "14:00", step: 30)
      ]

      ReservationTurn.create!(name: "Night", weekday: Time.now.wday, starts_at: "19:00", ends_at: "21:00", step: 30)

      travel_to Time.zone.now.beginning_of_day do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
    end

    it do
      item = json[:turns].find { |j| j["starts_at"].include?("12:00") }
      expect(item["preorder_reservation_group"]).to be_nil
    end
  end

  context "when setting reservation_min_hours_in_advance is set, should reflect that." do
    before do
      now = DateTime.parse("2025-03-12 12:00")
      Setting[:reservation_min_hours_in_advance] = 2
      ReservationTurn.create!(name: "Day", weekday: now.wday, starts_at: "12:00", ends_at: "16:00", step: 30)
      travel_to(now.beginning_of_day + 12.hours) do
        req(date: now.to_date.to_s)
      end
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
    end

    it do
      expect(json[:turns].length).to eq(1)
    end

    it do
      expect(json[:turns].map do |j|
               j["valid_times"]
             end.flatten).to match_array(%w[14:30 15:00 15:30 16:00])
    end
  end

  context "when setting reservation_min_hours_in_advance is more that 24, should have impact on other days." do
    before do
      Setting[:reservation_min_hours_in_advance] = 100
      ReservationTurn.create!(name: "Day", weekday: Time.zone.now.wday, starts_at: "12:00", ends_at: "16:00", step: 30)
      ReservationTurn.create!(name: "Day2", weekday: 1.day.from_now.wday, starts_at: "12:00", ends_at: "16:00",
                              step: 30)
      travel_to(Time.zone.now.beginning_of_day + 12.hours) do
        req(date: 1.day.from_now.to_date.to_s)
      end
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json[:turns]).not_to include(message: String)
    end

    it do
      expect(json[:turns].map do |j|
        j["valid_times"]
      end.flatten).to be_empty
    end
  end

  context "when a holiday covers partially a turn" do
    before do
      create(:reservation_turn, starts_at: "12:00", ends_at: "14:00", step: 30, weekday: Time.zone.now.wday)
      create(:holiday,
             from_timestamp: 2.days.ago,
             to_timestamp: 2.days.from_now,
             weekday: Time.zone.now.wday,
             weekly_from: "10:00",
             weekly_to: "13:00")

      travel_to(Time.zone.now.beginning_of_day) do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      expect(Holiday.all.count).to eq(1)
      expect(ReservationTurn.all.count).to eq(1)
    end

    it do
      expect(json[:turns].map do |j|
               j["valid_times"]
             end.flatten).to match_array(%w[13:30 14:00])
    end
  end

  context "when requested date is too far from max date" do
    before do
      Setting[:reservation_max_days_in_advance] = 9
    end

    [
      0, 1, 5, 7, 8, 9
    ].each do |days|
      context "when requested date is #{days} days from now, should return valid times." do
        before do
          create(:reservation_turn, starts_at: "12:00", ends_at: "14:00", step: 30,
                                    weekday: (Time.zone.now + days.days).wday)

          travel_to(Time.zone.now.beginning_of_day) do
            req(date: (Time.zone.now + days.days).to_date.to_s)
          end
        end

        it do
          expect(ReservationTurn.all.count).to eq(1)
          expect(response).to have_http_status(:ok)
          expect(json).not_to include(message: String)
        end

        it do
          expect(json[:turns].map do |j|
                   j["valid_times"]
                 end.flatten).not_to be_empty
        end
      end
    end

    [
      10, 11, 100, 1000
    ].each do |days|
      context "when requested date is #{days} days from now, should not return any time." do
        before do
          create(:reservation_turn, starts_at: "12:00", ends_at: "14:00", step: 30,
                                    weekday: (Time.zone.now + days.days).wday)

          travel_to(Time.zone.now.beginning_of_day) do
            req(date: (Time.zone.now + days.days).to_date.to_s)
          end
        end

        it do
          expect(ReservationTurn.all.count).to eq(1)
          expect(response).to have_http_status(:ok)
          expect(json).not_to include(message: String)
        end

        it do
          expect(json[:turns].map do |j|
                   j["valid_times"]
                 end.flatten).to eq([])
        end
      end
    end
  end

  context "when there are some ReservationTurnMessage for the requested date" do
    before do
      t = create(:reservation_turn, starts_at: "12:00", ends_at: "14:00", step: 30, weekday: Time.zone.now.wday)

      t.reservation_turn_messages << create(:reservation_turn_message, from_date: Time.zone.now.to_date,
                                                                       to_date: Time.zone.now.to_date).tap do |m|
        m.assign_translation("message", it: "primo messaggio", en: "first message")
        m.save!
      end

      t.reservation_turn_messages << create(:reservation_turn_message, from_date: 2.days.from_now,
                                                                       to_date: nil).tap do |m|
        m.assign_translation("message", it: "messaggio futuro", en: "future message")
        m.save!
      end

      t.reservation_turn_messages << create(:reservation_turn_message, from_date: nil, to_date: 2.days.ago).tap do |m|
        m.assign_translation("message", it: "messaggio passato", en: "past message")
        m.save!
      end

      t.reservation_turn_messages << create(:reservation_turn_message, from_date: nil, to_date: nil).tap do |m|
        m.assign_translation("message", it: "messaggio ognipresente", en: "always present message")
        m.save!
      end

      travel_to(Time.zone.now.beginning_of_day) do
        req(date: Time.zone.now.to_date.to_s)
      end
    end

    it do
      expect(response).to have_http_status(:ok)
      expect(json[:turns].count).to eq 1
      expect(json.dig(:turns, 0, :messages)).to be_a(Array)
      expect(json.dig(:turns, 0, :messages)).to all(be_a(Hash))
      expect(json.dig(:turns, 0, :messages)).to all(include(message: String))
      expect(json.dig(:turns, 0, :messages)).to all(include(message: String))
    end

    it {
      expect(json.dig(:turns, 0,
                      :messages).pluck(:message)).to contain_exactly("first message", "always present message")
    }
  end

  # Everything below runs with the clock frozen on Wednesday 2025-03-12 at 10:00 UTC (see `now`), so that results don't
  # depend on when the suite is executed.
  context "with a frozen clock" do
    let(:now) { Time.zone.parse("2025-03-12 10:00") }
    let(:today) { "2025-03-12" }
    let(:tomorrow) { "2025-03-13" }
    let(:all_times) { %w[12:00 12:30 13:00 13:30 14:00] }

    # One turn for each weekday, 12:00 - 14:00, one time every 30 minutes.
    let!(:turns) do
      (0..6).map do |weekday|
        create(:reservation_turn, name: "Lunch", weekday:, starts_at: "12:00", ends_at: "14:00", step: 30)
      end
    end

    let(:wednesday_turn) { turns[3] }

    before { travel_to(now) }

    # Makes the request and returns all the valid times of the provided date.
    def times_for(date, extra_params = {})
      req({ date: }.merge(extra_params))
      expect(response).to have_http_status(:ok)

      json[:turns].flat_map { |turn| turn[:valid_times] }
    end

    # Same as #times_for, but returns the PreorderReservationGroup of the first turn.
    def group_for(date, extra_params = {})
      req({ date: }.merge(extra_params))
      expect(response).to have_http_status(:ok)

      json.dig(:turns, 0, :preorder_reservation_group)
    end

    describe "date param" do
      [
        ["is missing", {}],
        ["is blank", { date: "" }],
        ["is only spaces", { date: "  " }],
        ["is not a date", { date: "foo" }],
        ["is a day that does not exist", { date: "2025-02-30" }],
        ["is a month that does not exist", { date: "2025-13-01" }],
        ["is february 29th of a non leap year", { date: "2025-02-29" }]
      ].each do |description, invalid_params|
        it "returns 400 when date #{description}" do
          req(invalid_params)

          expect(response).to have_http_status(:bad_request)
          expect(json[:message]).to match(/date/i)
          expect(json).not_to include(:turns)
        end
      end

      # The frontend sends dates without zero-padding, like 2025-3-5.
      %w[2025-03-12 2025-3-12 20250312 12/03/2025].each do |format|
        it "accepts #{format.inspect}" do
          expect(times_for(format)).to eq(all_times)
          expect(json[:turns].pluck(:id)).to eq([wednesday_turn.id])
        end
      end

      it "returns only the turns of the weekday of the date" do
        (0..6).each do |days|
          date = now.to_date + days.days
          req(date: date.to_s)

          expect(json[:turns].pluck(:weekday)).to eq([date.wday])
          expect(json[:turns].pluck(:id)).to eq([turns[date.wday].id])
        end
      end

      it "returns the turn without times when the date is in the past" do
        %w[2025-03-11 2025-03-05 2024-03-12].each do |past_date|
          expect(times_for(past_date)).to eq([])
          expect(json[:turns].length).to eq(1)
        end
      end

      it "works on february 29th of a leap year" do
        travel_to(Time.zone.parse("2028-02-28 10:00"))

        expect(times_for("2028-02-29")).to eq(all_times)
      end

      it "does not accept a list of dates" do
        [[today], { day: today }].each do |invalid_date|
          req(date: invalid_date)

          expect(response).to have_http_status(:bad_request)
          expect(json[:message]).to match(/date/i)
        end
      end

      it "ignores the time, when the date has one" do
        ["#{today} 15:00", "#{today}T00:00:00.000Z", "#{today}T23:59:59+01:00"].each do |date_with_time|
          expect(times_for(date_with_time)).to eq(all_times)
        end
      end
    end

    describe "current time" do
      {
        "2025-03-12 00:00:00" => %w[12:00 12:30 13:00 13:30 14:00],
        "2025-03-12 11:59:59" => %w[12:00 12:30 13:00 13:30 14:00],
        "2025-03-12 12:00:00" => %w[12:30 13:00 13:30 14:00],
        "2025-03-12 12:29:59" => %w[12:30 13:00 13:30 14:00],
        "2025-03-12 13:45:00" => %w[14:00],
        "2025-03-12 14:00:00" => [],
        "2025-03-12 23:59:59" => []
      }.each do |current_time, expected|
        it "returns #{expected.inspect} for today when it's #{current_time}" do
          travel_to(Time.zone.parse(current_time))

          expect(times_for(today)).to eq(expected)
          expect(times_for(tomorrow)).to eq(all_times)
        end
      end
    end

    describe "setting reservation_min_hours_in_advance" do
      # It's 10:00. The limit is excluded: with 2 hours in advance, 12:00 is not valid.
      {
        nil => %w[12:00 12:30 13:00 13:30 14:00],
        "" => %w[12:00 12:30 13:00 13:30 14:00],
        0 => %w[12:00 12:30 13:00 13:30 14:00],
        1 => %w[12:00 12:30 13:00 13:30 14:00],
        1.9 => %w[12:00 12:30 13:00 13:30 14:00],
        2 => %w[12:30 13:00 13:30 14:00],
        "2" => %w[12:30 13:00 13:30 14:00],
        2.25 => %w[12:30 13:00 13:30 14:00],
        2.5 => %w[13:00 13:30 14:00],
        3.75 => %w[14:00],
        4 => [],
        24 => []
      }.each do |hours, expected|
        it "returns #{expected.inspect} for today when it's #{hours.inspect}" do
          Setting[:reservation_min_hours_in_advance] = hours

          expect(times_for(today)).to eq(expected)
        end
      end

      it "is exact to the second" do
        Setting[:reservation_min_hours_in_advance] = 2

        travel_to(Time.zone.parse("2025-03-12 09:59:59"))
        expect(times_for(today)).to eq(all_times)

        travel_to(Time.zone.parse("2025-03-12 10:00:00"))
        expect(times_for(today)).to eq(all_times - ["12:00"])
      end

      it "goes beyond midnight" do
        Setting[:reservation_min_hours_in_advance] = 14
        travel_to(Time.zone.parse("2025-03-12 23:00"))

        expect(times_for(tomorrow)).to eq(%w[13:30 14:00])
        expect(times_for("2025-03-14")).to eq(all_times)
      end

      it "affects every date before the limit, when it's many days" do
        Setting[:reservation_min_hours_in_advance] = 51 # Friday at 13:00

        expect(times_for(today)).to eq([])
        expect(times_for(tomorrow)).to eq([])
        expect(times_for("2025-03-14")).to eq(%w[13:30 14:00])
        expect(times_for("2025-03-15")).to eq(all_times)
      end

      it "affects all the turns of the day" do
        create(:reservation_turn, name: "Dinner", weekday: 3, starts_at: "19:00", ends_at: "20:00", step: 30)

        Setting[:reservation_min_hours_in_advance] = 3
        req(date: today)
        expect(json[:turns].to_h { |t| [t[:name], t[:valid_times]] }).to eq("Lunch" => %w[13:30 14:00],
                                                                            "Dinner" => %w[19:00 19:30 20:00])

        Setting[:reservation_min_hours_in_advance] = 9
        req(date: today)
        expect(json[:turns].to_h { |t| [t[:name], t[:valid_times]] }).to eq("Lunch" => [], "Dinner" => %w[19:30 20:00])
      end
    end

    describe "setting reservation_max_days_in_advance" do
      # days => [last date with times, first date without times]
      {
        1 => %w[2025-03-13 2025-03-14],
        "1" => %w[2025-03-13 2025-03-14],
        1.9 => %w[2025-03-13 2025-03-14], # decimals are ignored
        7 => %w[2025-03-19 2025-03-20],
        20 => %w[2025-04-01 2025-04-02],
        365 => %w[2026-03-12 2026-03-13]
      }.each do |days, (last_valid, first_invalid)|
        it "accepts dates until #{last_valid} when it's #{days.inspect}" do
          Setting[:reservation_max_days_in_advance] = days

          expect(times_for(today)).to eq(all_times)
          expect(times_for(last_valid)).to eq(all_times)
          expect(times_for(first_invalid)).to eq([])
          expect(json[:turns].length).to eq(1)
        end
      end

      [0, "0", ""].each do |value|
        it "has no limit when it's #{value.inspect}" do
          Setting[:reservation_max_days_in_advance] = value

          expect(times_for("2025-04-12")).to eq(all_times)
          expect(times_for("2034-03-12")).to eq(all_times)
        end
      end

      it "is 30 days by default" do
        Setting.where(key: :reservation_max_days_in_advance).delete_all

        expect(times_for("2025-04-11")).to eq(all_times)
        expect(times_for("2025-04-12")).to eq([])
      end

      it "does not depend on the current time: the last day is always entirely available" do
        Setting[:reservation_max_days_in_advance] = 1
        create(:reservation_turn, name: "Night", weekday: 4, starts_at: "23:00", ends_at: "23:59", step: 59)

        ["2025-03-12 00:00:00", "2025-03-12 23:59:59"].each do |current_time|
          travel_to(Time.zone.parse(current_time))

          expect(times_for(tomorrow)).to match_array(all_times + %w[23:00 23:59])
          expect(times_for("2025-03-14")).to eq([])
        end
      end

      it "moves forward when the day changes" do
        Setting[:reservation_max_days_in_advance] = 1
        expect(times_for("2025-03-14")).to eq([])

        travel_to(Time.zone.parse("2025-03-13 00:00"))
        expect(times_for("2025-03-14")).to eq(all_times)
      end
    end

    describe "both min hours and max days in advance" do
      it "returns only the times between the two limits" do
        Setting[:reservation_min_hours_in_advance] = 27 # tomorrow at 13:00
        Setting[:reservation_max_days_in_advance] = 2

        expect(times_for(today)).to eq([])
        expect(times_for(tomorrow)).to eq(%w[13:30 14:00])
        expect(times_for("2025-03-14")).to eq(all_times)
        expect(times_for("2025-03-15")).to eq([])
      end

      it "never returns times when min hours is after max days" do
        Setting[:reservation_min_hours_in_advance] = 72
        Setting[:reservation_max_days_in_advance] = 1

        (0..7).each { |days| expect(times_for((now.to_date + days.days).to_s)).to eq([]) }
      end
    end

    describe "settings in the response" do
      it "returns the default values when they were never set" do
        Setting.delete_all
        req(date: today)

        expect(json[:settings]).to eq("reservation_max_days_in_advance" => 30, "reservation_min_hours_in_advance" => 0)
      end

      it "returns the current values, as strings" do
        Setting[:reservation_max_days_in_advance] = 12
        Setting[:reservation_min_hours_in_advance] = 1.5
        req(date: today)

        expect(json[:settings]).to eq("reservation_max_days_in_advance" => "12",
                                      "reservation_min_hours_in_advance" => "1.5")
      end
    end

    describe "changing the settings from the admin API" do
      include_context REQUEST_AUTHENTICATION_CONTEXT
      let(:current_user_root_at) { Time.zone.now }

      before { Setting.create_missing }

      def update_setting(key, value)
        patch "/v1/admin/settings/#{key}", headers: auth_headers, params: { value: }
      end

      it "applies reservation_min_hours_in_advance right away" do
        expect(times_for(today)).to eq(all_times)

        update_setting(:reservation_min_hours_in_advance, 3)
        expect(response).to have_http_status(:ok)
        expect(times_for(today)).to eq(%w[13:30 14:00])
        expect(json.dig(:settings, :reservation_min_hours_in_advance)).to eq("3")

        update_setting(:reservation_min_hours_in_advance, 0)
        expect(times_for(today)).to eq(all_times)
      end

      it "applies reservation_max_days_in_advance right away" do
        expect(times_for("2025-03-20")).to eq(all_times)

        update_setting(:reservation_max_days_in_advance, 7)
        expect(response).to have_http_status(:ok)
        expect(times_for("2025-03-20")).to eq([])
        expect(json.dig(:settings, :reservation_max_days_in_advance)).to eq("7")

        update_setting(:reservation_max_days_in_advance, 8)
        expect(times_for("2025-03-20")).to eq(all_times)
      end

      it "keeps the previous values when the new ones are rejected" do
        update_setting(:reservation_min_hours_in_advance, 3)
        update_setting(:reservation_max_days_in_advance, 7)

        %i[reservation_min_hours_in_advance reservation_max_days_in_advance].each do |key|
          update_setting(key, -1)
          expect(response).to have_http_status(:unprocessable_entity)
        end

        expect(times_for(today)).to eq(%w[13:30 14:00])
        expect(times_for("2025-03-19")).to eq(all_times)
        expect(times_for("2025-03-20")).to eq([])
      end

      it "is not affected by the other settings" do
        {
          max_people_per_reservation: 1,
          reservation_min_hours_advance_cancel: 48,
          cover_price: 100,
          default_language: "it",
          nexi_auto_refund_cancelled_reservations: "false"
        }.each do |key, value|
          update_setting(key, value)
          expect(response).to have_http_status(:ok)
          expect(times_for(today, people: 4)).to eq(all_times)
        end
      end
    end

    describe "people param" do
      it "never changes the valid times, not even above max_people_per_reservation" do
        Setting[:max_people_per_reservation] = 5

        [nil, "", 0, 1, 5, 6, 1000].each { |people| expect(times_for(today, people:)).to eq(all_times) }
      end

      context "when the turn has a group with min_people" do
        let!(:group) { create(:preorder_reservation_group, min_people: 5).tap { |g| g.turns = [wednesday_turn] } }

        it "returns the group only when people is at least min_people" do
          [1, 4].each { |people| expect(group_for(today, people:)).to be_nil }
          [5, 6, 100].each { |people| expect(group_for(today, people:)).to include("id" => group.id) }
        end

        it "returns the group when people is missing or blank" do
          expect(group_for(today)).to include("id" => group.id)
          expect(group_for(today, people: "")).to include("id" => group.id)
        end

        it "reflects changes to min_people" do
          expect(group_for(today, people: 4)).to be_nil

          group.update!(min_people: 4)
          expect(group_for(today, people: 4)).to include("id" => group.id)

          group.update!(min_people: nil)
          expect(group_for(today, people: 1)).to include("id" => group.id)
        end

        it "accepts spaces around people" do
          expect(group_for(today, people: " 5 ")).to include("id" => group.id)
          expect(group_for(today, people: " 4 ")).to be_nil
        end
      end

      ["abc", "2.5", "-1", "5 people", "2147483648", "99999999999999", ["5"], { a: 5 }].each do |people|
        it "returns 400 when people is #{people.inspect}" do
          req(date: today, people:)

          expect(response).to have_http_status(:bad_request)
          expect(json[:message]).to match(/people/i)
          expect(json).not_to include(:turns)
        end
      end

      it "accepts the biggest number the database can compare" do
        expect(times_for(today, people: "2147483647")).to eq(all_times)
      end
    end

    describe "payment groups" do
      let!(:group) do
        create(:preorder_reservation_group, payment_value: 10).tap { |g| g.turns = [wednesday_turn] }
      end

      it "returns the group only for its turn, keeping the valid times" do
        expect(group_for(today)).to include("id" => group.id, "payment_value" => 10)
        expect(json.dig(:turns, 0, :valid_times)).to eq(all_times)
        expect(group_for("2025-03-19")).to include("id" => group.id)
        expect(group_for(tomorrow)).to be_nil
      end

      it "reflects changes to the group" do
        group.update!(payment_value: 25)
        expect(group_for(today)).to include("payment_value" => 25)

        group.inactive!
        expect(group_for(today)).to be_nil

        group.active!
        expect(group_for(today)).to include("id" => group.id)

        group.destroy!
        expect(group_for(today)).to be_nil
      end

      it "returns the group when now is between active_from and active_to" do
        group.update!(active_from: 1.day.ago, active_to: 1.day.from_now)

        expect(group_for(today)).to include("id" => group.id)
      end

      {
        "not active yet" => { active_from: Time.zone.parse("2025-03-13 10:00") },
        "expired" => { active_to: Time.zone.parse("2025-03-11 10:00") }
      }.each do |description, attributes|
        it "agrees with datetime_requires_payment when the group is #{description}" do
          group.update!(attributes)

          get "/v1/reservations/datetime_requires_payment", params: { date: today, time: "12:00", people: 2 }
          expect(json.fetch(:preorder_reservation_group)).to be_nil
          expect(group_for(today)).to be_nil
        end
      end
    end

    describe "table types availability" do
      let(:table_type) { create(:table_type) }
      let(:other_table_type) { create(:table_type) }

      let!(:group) do
        create(:preorder_reservation_group).tap do |g|
          g.turns = [wednesday_turn]
          g.add_table_type!(table_type:, people_per_turn: 10, price: 4)
          g.add_table_type!(table_type: other_table_type, people_per_turn: 4, price: 8)
        end
      end

      def available_table_types(people = nil)
        group_for(today, people:)["table_type_to_preorder_reservation_groups"].pluck("table_type_id")
      end

      def reserve(**attributes)
        create(:reservation, { datetime: "#{today} 12:00", table_type:, adults: 6, children: 0 }.merge(attributes))
      end

      it "returns only the table types with enough seats for the requested people" do
        expect(available_table_types).to contain_exactly(table_type.id, other_table_type.id)
        expect(available_table_types(4)).to contain_exactly(table_type.id, other_table_type.id)
        expect(available_table_types(5)).to eq([table_type.id])
        expect(available_table_types(10)).to eq([table_type.id])
        expect(available_table_types(11)).to eq([])
        expect(json.dig(:turns, 0, :valid_times)).to eq(all_times)
      end

      it "counts both adults and children" do
        reserve(adults: 3, children: 3)

        expect(available_table_types(4)).to include(table_type.id)
        expect(available_table_types(5)).not_to include(table_type.id)
      end

      it "gives the seats back when the reservation is cancelled or deleted" do
        reservation = reserve

        %w[active arrived noshow].each do |status|
          reservation.update!(status:)
          expect(available_table_types(5)).to eq([])
        end

        %w[cancelled deleted].each do |status|
          reservation.update!(status:)
          expect(available_table_types(5)).to eq([table_type.id])
        end
      end

      it "ignores reservations of other days, turns and table types" do
        create(:reservation_turn, name: "Dinner", weekday: 3, starts_at: "19:00", ends_at: "21:00")
        reserve(datetime: "2025-03-19 12:00")
        reserve(datetime: "#{today} 19:00")
        reserve(table_type: other_table_type, adults: 4)

        expect(available_table_types(10)).to eq([table_type.id])
        expect(available_table_types(1)).to eq([table_type.id])
      end

      it "does not return table types that are not active, as they can't be reserved" do
        %w[inactive deleted].each do |status|
          other_table_type.update!(status:)
          expect(available_table_types).to eq([table_type.id])
        end

        other_table_type.update!(status: :active)
        expect(available_table_types).to contain_exactly(table_type.id, other_table_type.id)
      end

      it "reflects changes to people_per_turn" do
        reserve
        expect(available_table_types(5)).to eq([])

        group.table_type_to_preorder_reservation_groups.find_by!(table_type:).update!(people_per_turn: 11)
        expect(available_table_types(5)).to eq([table_type.id])
      end
    end

    describe "changing the turns" do
      {
        15 => %w[12:00 12:15 12:30 12:45 13:00 13:15 13:30 13:45 14:00],
        50 => %w[12:00 12:50 13:40], # The end of the turn is not reached
        60 => %w[12:00 13:00 14:00],
        120 => %w[12:00 14:00],
        121 => %w[12:00]
      }.each do |step, expected|
        it "returns #{expected.inspect} when step is #{step}" do
          wednesday_turn.update!(step:)

          expect(times_for(today)).to eq(expected)
        end
      end

      it "can't have a step that is not a positive integer" do
        [0, -30, 0.5, nil].each do |step|
          expect(wednesday_turn.update(step:)).to be(false)
        end

        expect(times_for(today)).to eq(all_times)
      end

      # Turns saved before the validation existed: the request must end, without times.
      [0, -30].each do |step|
        it "returns no times, instead of looping forever, when a turn already has step #{step}" do
          wednesday_turn.update_column(:step, step) # rubocop:disable Rails/SkipsModelValidations

          Timeout.timeout(5) { expect(times_for(today)).to eq([]) }
          expect(json[:turns].pluck(:id)).to eq([wednesday_turn.id])
        end
      end

      it "returns every minute when step is 1" do
        wednesday_turn.update!(step: 1)
        times = times_for(today)

        expect(times.length).to eq(121)
        expect(times).to include("12:00", "12:01", "13:59", "14:00")
      end

      it "reflects changes to hours and weekday" do
        wednesday_turn.update!(starts_at: "12:15", ends_at: "13:15")
        expect(times_for(today)).to eq(%w[12:15 12:45 13:15])

        turns[4].destroy!
        wednesday_turn.update!(weekday: 4)
        expect(times_for(today)).to eq([])
        expect(json[:turns]).to eq([])
        expect(times_for(tomorrow)).to eq(%w[12:15 12:45 13:15])
      end

      it "stops at the end of the day, without times of the day after" do
        wednesday_turn.update!(starts_at: "23:00", ends_at: "23:59")

        expect(times_for(today)).to eq(%w[23:00 23:30])
        expect(times_for(tomorrow)).to eq(all_times)
      end
    end

    describe "changing the holidays" do
      it "removes the times of a specific holiday, limits included, and restores them when it's deleted" do
        holiday = create(:holiday, from_timestamp: "#{today} 12:30", to_timestamp: "#{today} 13:30")
        expect(times_for(today)).to eq(%w[12:00 14:00])
        expect(json[:holidays].pluck(:id)).to eq([holiday.id])

        holiday.update!(to_timestamp: "#{today} 13:00")
        expect(times_for(today)).to eq(%w[12:00 13:30 14:00])

        holiday.destroy!
        expect(times_for(today)).to eq(all_times)
        expect(json[:holidays]).to eq([])
      end

      it "returns a future holiday only for the dates it covers" do
        create(:holiday, from_timestamp: "2025-03-14 13:00", to_timestamp: "2025-03-16 12:30")

        expect(times_for(tomorrow)).to eq(all_times)
        expect(json[:holidays]).to eq([])
        expect(times_for("2025-03-14")).to eq(%w[12:00 12:30])
        expect(times_for("2025-03-15")).to eq([])
        expect(json[:holidays].length).to eq(1)
        expect(times_for("2025-03-16")).to eq(%w[13:00 13:30 14:00])
        expect(times_for("2025-03-17")).to eq(all_times)
        expect(json[:holidays]).to eq([])
      end

      it "applies a weekly holiday only to its weekday, limits included" do
        create(:holiday, from_timestamp: now, to_timestamp: nil, weekday: 4, weekly_from: "12:30", weekly_to: "13:00")

        expect(times_for(today)).to eq(all_times)
        expect(times_for(tomorrow)).to eq(%w[12:00 13:30 14:00])
        expect(times_for("2025-03-20")).to eq(%w[12:00 13:30 14:00])
      end

      it "is combined with the settings" do
        create(:holiday, from_timestamp: "#{today} 13:30", to_timestamp: "#{today} 13:45")
        Setting[:reservation_min_hours_in_advance] = 2.5

        expect(times_for(today)).to eq(%w[13:00 14:00])
      end
    end

    # What this endpoint offers must be accepted by POST /v1/reservations, and the other way around.
    describe "consistency with the creation of a reservation" do
      let(:candidates) do
        [today, tomorrow, "2025-03-14", "2025-03-15"].flat_map { |date| all_times.map { |time| "#{date} #{time}" } }
      end

      before do
        CreateMissingImages.run!
        Setting[:reservation_min_hours_in_advance] = 26.75 # tomorrow at 12:45
        Setting[:reservation_max_days_in_advance] = 2
        create(:holiday, from_timestamp: "2025-03-14 12:00", to_timestamp: "2025-03-14 13:00")
      end

      def reservation_accepted?(datetime)
        post "/v1/reservations", params: {
          first_name: "Mario", last_name: "Rossi", email: "mario.rossi@example.com", phone: "+393331234567",
          adults: 2, children: 0, lang: "en", datetime:
        }

        response.successful?
      end

      it "offers exactly the times that can be reserved" do
        offered = candidates.map { |c| c.split.first }.uniq.flat_map do |date|
          times_for(date, people: 2).map { |time| "#{date} #{time}" }
        end

        expect(offered).to eq(["2025-03-13 13:00", "2025-03-13 13:30", "2025-03-13 14:00",
                               "2025-03-14 13:30", "2025-03-14 14:00"])
        expect(candidates.select { |datetime| reservation_accepted?(datetime) }).to eq(offered)
      end
    end
  end
end
