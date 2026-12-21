# frozen_string_literal: true

require "rails_helper"

RSpec.describe CleanupDatabase::MergeIdenticalMenuItems, type: :interaction do
  subject(:run) { described_class.run!(dry_run: false) }

  let(:texts) { { "name" => { it: "Piccante", en: "Spicy" }, "description" => { it: "Molto", en: "Very" } } }

  def create_image(file: "cat.jpeg", filename: "cat.jpeg", **attrs)
    create(:image, filename:, **attrs).tap do |image|
      image.attached_image.attach(io: Rails.root.join("spec/fixtures/files", file).open, filename:)
    end
  end

  {
    menu_tag: [:tags, Menu::TagsInDish, :menu_tag_id],
    menu_ingredient: [:ingredients, Menu::IngredientsInDish, :menu_ingredient_id],
    menu_allergen: [:allergens, Menu::AllergensInDish, :menu_allergen_id]
  }.each do |factory, (association, join_model, foreign_key)|
    context "with #{association}" do
      define_method(:create_item) do |texts: self.texts, image: nil, **attrs|
        attrs[:color] ||= "#ff0000" if factory == :menu_tag
        item = build(factory, name: nil, description: nil, **attrs)
        texts.each { |attribute, value| item.assign_translation(attribute, value) }
        item.save!
        item.image = image if image
        item
      end

      define_method(:create_dish) do |*items, status: "active"|
        create(:menu_dish, status:).tap { |dish| items.each { |item| dish.public_send(association) << item } }
      end

      define_method(:links) do |dish|
        join_model.where(menu_dish_id: dish.id).order(:index).pluck(:index, foreign_key)
      end

      def statuses(*items)
        items.map { |item| item.reload.status }
      end

      it "merges identical items and moves the dishes to the one that is kept" do
        kept, other1, other2 = Array.new(3) { create_item }
        dishes = [create_dish(kept), create_dish(other1), create_dish(other2, status: "inactive")]

        expect(run[kept.class.name]).to eq(other1.id => kept.id, other2.id => kept.id)

        expect(statuses(kept, other1, other2)).to eq(%w[active deleted deleted])
        expect(dishes.map { |dish| links(dish) }).to all(eq([[0, kept.id]]))
      end

      it "moves the references of deleted dishes too" do
        kept, other = Array.new(2) { create_item }
        create_dish(kept)
        deleted_dish = create_dish(other, status: "deleted")

        run

        expect(links(deleted_dish)).to eq([[0, kept.id]])
      end

      it "keeps an item used by a dish over an older unused one" do
        unused, used = Array.new(2) { create_item }
        dish = create_dish(used)

        run

        expect(statuses(unused, used)).to eq(%w[deleted active])
        expect(links(dish)).to eq([[0, used.id]])
      end

      it "keeps the oldest one when none is used" do
        items = Array.new(3) { create_item }

        run

        expect(statuses(*items)).to eq(%w[active deleted deleted])
      end

      it "preserves the position in the dish" do
        kept, other = Array.new(2) { create_item }
        before, after = %w[A B].map { |name| create_item(texts: { "name" => { it: name } }) }
        create_dish(kept)
        dish = create_dish(before, other, after)

        run

        expect(links(dish)).to eq([[0, before.id], [1, kept.id], [2, after.id]])
      end

      it "leaves only one reference, without gaps, when a dish has both items" do
        kept, other = Array.new(2) { create_item }
        middle, last = %w[A B].map { |name| create_item(texts: { "name" => { it: name } }) }
        dish1 = create_dish(kept, middle, other, last)
        dish2 = create_dish(other, middle, kept, last)

        run

        expect([links(dish1), links(dish2)]).to all(eq([[0, kept.id], [1, middle.id], [2, last.id]]))
      end

      {
        "name in one language" => { "name" => { it: "Piccante", en: "Hot" },
                                    "description" => { it: "Molto", en: "Very" } },
        "case of the name" => { "name" => { it: "piccante", en: "Spicy" },
                                "description" => { it: "Molto", en: "Very" } },
        "missing translation" => { "name" => { it: "Piccante" }, "description" => { it: "Molto", en: "Very" } },
        "description" => { "name" => { it: "Piccante", en: "Spicy" }, "description" => { it: "Poco", en: "Very" } },
        "language of the texts" => { "name" => { it: "Spicy", en: "Piccante" },
                                     "description" => { it: "Molto", en: "Very" } }
      }.each do |difference, other_texts|
        it "does not merge items with different #{difference}" do
          items = [create_item, create_item(texts: other_texts)]

          expect(run.values).to all(be_empty)
          expect(statuses(*items)).to all(eq("active"))
        end
      end

      it "does not merge items with different additional data" do
        items = [create_item, create_item(other: { "a" => 1 })]

        run

        expect(statuses(*items)).to all(eq("active"))
      end

      it "ignores deleted items" do
        items = [create_item(status: "deleted"), create_item]

        run

        expect(statuses(*items)).to eq(%w[deleted active])
      end

      it "merges items with different images having the same file and filename" do
        items = Array.new(2) { create_item(image: create_image) }

        run

        expect(statuses(*items)).to eq(%w[active deleted])
      end

      it "merges items sharing the same image, even when its file is missing" do
        image = create_image
        items = Array.new(2) { create_item(image:) }
        image.attached_image.blob.service.delete(image.attached_image.blob.key)

        run

        expect(statuses(*items)).to eq(%w[active deleted])
      end

      it "does not merge items with different files, filenames, or only one image" do
        items = [create_item,
                 create_item(image: create_image),
                 create_item(image: create_image(file: "joke.txt")),
                 create_item(image: create_image(filename: "other.jpeg"))]

        run

        expect(statuses(*items)).to all(eq("active"))
      end

      it "does not merge items whose image files are missing" do
        items = Array.new(2) do
          image = create_image
          image.attached_image.blob.service.delete(image.attached_image.blob.key)
          create_item(image:)
        end

        run

        expect(statuses(*items)).to all(eq("active"))
      end

      it "makes no changes by default, only prints what would be merged" do
        kept, other = Array.new(2) { create_item }
        dish = create_dish(kept, other)

        expect { described_class.run! }.to output(/Spicy: keep #{kept.id}, merge #{other.id}$/).to_stdout

        expect(statuses(kept, other)).to all(eq("active"))
        expect(links(dish)).to eq([[0, kept.id], [1, other.id]])
      end

      it "finds nothing more when run again" do
        2.times { create_item }
        described_class.run!(dry_run: false)

        expect(described_class.run!(dry_run: false).values).to all(be_empty)
      end

      it "does not merge an item edited after the comparison" do
        items = Array.new(2) { create_item }
        interaction = described_class.new(dry_run: false)
        allow(interaction).to receive(:find_merges).and_wrap_original do |original, model|
          original.call(model).tap do
            Mobility.with_locale(:it) { items.last.update!(name: "Changed") } if model == items.last.class
          end
        end

        interaction.execute

        expect(statuses(*items)).to all(eq("active"))
      end
    end
  end

  it "does not merge different types" do
    items = %i[menu_tag menu_ingredient menu_allergen].map { |f| create(f, name: "Pesce", description: "Buono") }

    run

    expect(items.map { |item| item.reload.status }).to all(eq("active"))
  end

  it "does not merge tags with different colors" do
    tags = %w[#ff0000 #00ff00].map { |color| create(:menu_tag, name: "Pesce", description: "Buono", color:) }

    run

    expect(tags.map { |tag| tag.reload.status }).to all(eq("active"))
  end

  it "saves the other merges when one fails, without leaving it half done" do
    attrs = { description: "Buono", color: "#ff0000" }
    failing = create_list(:menu_tag, 2, name: "Pesce", **attrs)
    working = create_list(:menu_tag, 2, name: "Carne", **attrs)
    dishes = [*failing, *working].map { |tag| create(:menu_dish).tap { |dish| dish.tags << tag } }
    Menu::Tag.where(id: failing.map(&:id)).update_all(color: "red") # rubocop:disable Rails/SkipsModelValidations

    expect(run["Menu::Tag"]).to eq(working.last.id => working.first.id)

    expect(failing.map { |tag| tag.reload.status }).to all(eq("active"))
    expect(dishes.map { |dish| dish.reload.tags.ids })
      .to eq([*failing, working.first, working.first].map { |tag| [tag.id] })
  end
end
