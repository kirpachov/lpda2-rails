# frozen_string_literal: true

require "rails_helper"

RSpec.describe CleanupDatabase::DeleteDuplicatedMenuItems, type: :interaction do
  subject(:run) { described_class.run!(dry_run: false) }

  {
    menu_tag: :tags,
    menu_ingredient: :ingredients,
    menu_allergen: :allergens
  }.each do |factory, association|
    context "with #{association}" do
      def deleted?(item)
        item.reload.deleted?
      end

      define_method(:create_item) do |it_name, en_name = nil, **attrs|
        item = build(factory, name: nil, created_at: 1.week.ago, **attrs)
        item.assign_translation("name", { it: it_name, en: en_name }.compact)
        item.save!
        item
      end

      define_method(:create_dish) do |*items, status: "active"|
        create(:menu_dish, status:).tap { |dish| dish.public_send(association) << items }
      end

      it "deletes unused duplicates and keeps the ones used by a dish" do
        unused_old = create_item("Piccante", "Spicy")
        used = create_item("Piccante", "Spicy")
        also_used = create_item("Piccante", "Spicy")
        unused_new = create_item("Piccante", "Spicy")
        dish = create_dish(used)
        create_dish(also_used, status: "inactive")

        expect(run[used.class.name]).to eq([unused_old.id, unused_new.id])

        expect([unused_old, unused_new].map { |item| deleted?(item) }).to all(be(true))
        expect([used, also_used].map { |item| deleted?(item) }).to all(be(false))
        expect(dish.reload.public_send(association)).to eq([used])
      end

      it "keeps the oldest one when none is used" do
        items = Array.new(3) { create_item("Piccante", "Spicy") }

        run

        expect(items.map { |item| deleted?(item) }).to eq([false, true, true])
      end

      it "considers unused the items associated only to deleted dishes" do
        kept = create_item("Piccante")
        in_deleted_dish = create_item("Piccante")
        create_dish(kept)
        create_dish(in_deleted_dish, status: "deleted")

        run

        expect(deleted?(kept)).to be(false)
        expect(deleted?(in_deleted_dish)).to be(true)
      end

      it "does not delete unused items that are not duplicated" do
        items = [create_item("Piccante", "Spicy"), create_item("Piccante", "Hot"), create_item("Piccante"),
                 create_item("Pesce")]

        run

        expect(items.map { |item| deleted?(item) }).to all(be(false))
      end

      it "ignores case and extra spaces when comparing names" do
        used = create_item("Specialità della casa")
        duplicate = create_item("  SPECIALITÀ  della casa ")
        create_dish(used)

        run

        expect(deleted?(used)).to be(false)
        expect(deleted?(duplicate)).to be(true)
      end

      it "does not consider duplicated the items without name" do
        items = [create_item(nil), create_item(nil)]

        run

        expect(items.map { |item| deleted?(item) }).to all(be(false))
      end

      it "does not count already deleted items as duplicates" do
        already_deleted = create_item("Piccante", status: "deleted")
        active = create_item("Piccante")

        run

        expect(deleted?(already_deleted)).to be(true)
        expect(deleted?(active)).to be(false)
      end

      it "leaves alone items created recently" do
        old = create_item("Piccante")
        recent = create_item("Piccante", created_at: 1.hour.ago)
        create_dish(old)

        run

        expect(deleted?(recent)).to be(false)
      end

      it "makes no changes by default, only prints what would be deleted" do
        items = Array.new(2) { create_item("Piccante") }

        expect do
          expect(described_class.run![items.first.class.name]).to eq([items.last.id])
        end.to output(/piccante: #{items.last.id}/).to_stdout

        expect(items.map { |item| deleted?(item) }).to all(be(false))
      end

      it "does nothing when run twice" do
        2.times { create_item("Piccante") }

        described_class.run!(dry_run: false)

        expect(run.values).to all(be_empty)
      end
    end
  end

  it "does not mix different types with the same name" do
    items = [create(:menu_tag, name: "Pesce", created_at: 1.week.ago),
             create(:menu_ingredient, name: "Pesce", created_at: 1.week.ago),
             create(:menu_allergen, name: "Pesce", created_at: 1.week.ago)]

    run

    expect(items.map { |item| item.reload.status }).to all(eq("active"))
  end

  it "goes on when a record is not valid" do
    create(:menu_tag, name: "Pesce", created_at: 1.week.ago)
    invalid = create(:menu_tag, name: "Pesce", created_at: 1.week.ago)
    valid = create(:menu_tag, name: "Pesce", created_at: 1.week.ago)
    invalid.update_column(:color, "red") # rubocop:disable Rails/SkipsModelValidations

    expect(run["Menu::Tag"]).to eq([valid.id])
    expect(invalid.reload.status).to eq("active")
  end

  it "tracks the change" do
    items = create_list(:menu_tag, 2, name: "Pesce", created_at: 1.week.ago)
    SaveModelChangeJob.clear

    run

    expect(SaveModelChangeJob.jobs.pluck("args").flatten).to contain_exactly(
      include("record_type" => "Menu::Tag", "record_id" => items.last.id, "change_type" => "update")
    )
  end
end
