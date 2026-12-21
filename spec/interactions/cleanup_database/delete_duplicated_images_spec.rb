# frozen_string_literal: true

require "rails_helper"

RSpec.describe CleanupDatabase::DeleteDuplicatedImages, type: :interaction do
  subject(:run) { described_class.run!(dry_run: false) }

  def create_image(content = "same", filename: "pizza.jpg", created_at: 1.week.ago, **attrs)
    create(:image, filename:, created_at:, **attrs).tap do |image|
      image.attached_image.attach(io: StringIO.new(content), filename:, content_type: "image/jpeg", identify: false)
    end
  end

  def active?(*images)
    images.map { |image| image.reload.active? }
  end

  describe "which images are duplicated" do
    it "keeps the oldest one and marks the others as deleted, without removing records and files" do
      images = Array.new(3) { create_image }

      expect { expect(run).to eq(images[0].id => [images[1].id, images[2].id]) }
        .to not_change(Image, :count).and not_change(ActiveStorage::Blob, :count)

      expect(images.map { |image| image.reload.status }).to eq(%w[active deleted deleted])
      expect(images.map(&:download)).to all(eq("same"))
    end

    it "does not trust the saved checksum: different files with same name and size are not duplicated" do
      images = [create_image("aaaa"), create_image("bbbb")]
      ActiveStorage::Blob.update_all(checksum: "same")

      expect(run).to be_empty
      expect(active?(*images)).to all(be(true))
    end

    it "does not merge images with different filename or content type, nor the ones already deleted" do
      other_type = create_image
      other_type.attached_image.blob.update!(content_type: "image/png")
      images = [create_image, create_image(filename: "pasta.jpg"), other_type]
      already_deleted = Array.new(2) { create_image("old", status: "deleted") }

      expect(run).to be_empty
      expect(active?(*images)).to all(be(true))
      expect(active?(*already_deleted)).to all(be(false))
    end

    it "ignores the filename when asked to" do
      images = [create_image, create_image(filename: "pasta.jpg")]

      described_class.run!(dry_run: false, match_filename: false)

      expect(active?(*images)).to eq([true, false])
    end

    it "never touches images with a key, nor uses them in place of others" do
      images = [create_image(key: "email_images_logo"), create_image(key: "email_images_logo2"), create_image]

      expect(run).to be_empty
      expect(active?(*images)).to all(be(true))
    end

    it "leaves alone images created recently" do
      images = [create_image, create_image(created_at: 1.hour.ago)]

      expect(run).to be_empty
      expect(active?(*images)).to all(be(true))
    end

    it "skips images without file" do
      images = Array.new(4) { create_image }
      images.first(2).each { |image| image.attached_image.blob.then { |blob| blob.service.delete(blob.key) } }

      expect(run).to eq(images[2].id => [images[3].id])
      expect(active?(*images)).to eq([true, true, true, false])
    end

    it "does nothing when run twice" do
      2.times { create_image }
      described_class.run!(dry_run: false)

      expect(run).to be_empty
    end
  end

  describe "references" do
    it "moves every type of reference to the kept image" do
      kept, *duplicates = Array.new(3) { create_image }
      dish = create(:menu_dish)
      category = create(:menu_category)
      tag = create(:menu_tag)
      dish.images << duplicates[0]
      category.images << duplicates[1]
      tag.image = duplicates[1]
      pixel = create(:log_image_pixel, :with_record, :with_delivered_email, image: duplicates[0])

      run

      expect(dish.reload.images).to eq([kept])
      expect(category.reload.images).to eq([kept])
      expect(tag.reload.image).to eq(kept)
      expect(pixel.reload.image).to eq(kept)
    end

    it "keeps the order of the images, and the first one when a record has the same image more than once" do
      kept = create_image
      duplicate = create_image
      other = create_image("other")
      last = create_image("last")
      dish = create(:menu_dish)
      [duplicate, other, kept, last].each { |image| dish.images << image }

      run

      expect(dish.reload.images.to_a).to eq([kept, other, last])
    end

    it "moves the variant when the kept image does not have one" do
      kept = create_image
      duplicate = create_image
      variant = create_image("blur", original: duplicate, tag: "blur")

      run

      expect(active?(kept, duplicate, variant)).to eq([true, false, true])
      expect(kept.reload.blur_image).to eq(variant)
    end

    it "marks as deleted the variants in excess, moving their references" do
      kept = create_image
      duplicate = create_image
      kept_variant = create_image("blur", original: kept, tag: "blur")
      variant = create_image("blur", original: duplicate, tag: "blur")
      dish = create(:menu_dish)
      dish.images << variant

      run

      expect(active?(kept, duplicate, kept_variant, variant)).to eq([true, false, true, false])
      expect(dish.reload.images).to eq([kept_variant])
    end
  end

  describe "safety" do
    it "makes no changes by default, only prints what would be marked as deleted" do
      images = Array.new(2) { create_image }

      expect { expect(described_class.run!).to eq(images[0].id => [images[1].id]) }
        .to output(/pizza.jpg: keep #{images[0].id}, mark as deleted #{images[1].id}/).to_stdout

      expect(active?(*images)).to all(be(true))
    end

    it "skips an image whose file has been replaced in the meantime" do
      images = Array.new(3) { create_image }
      call = described_class.new(dry_run: false)
      groups = call.send(:duplicated_groups)
      images[1].attached_image.attach(io: StringIO.new("new"), filename: "pizza.jpg", content_type: "image/jpeg")
      allow(call).to receive(:duplicated_groups).and_return(groups)

      expect(call.execute).to eq(images[0].id => [images[2].id])
      expect(images[1].reload.download).to eq("new")
    end

    it "changes nothing in a group when something goes wrong, and keeps what has been already merged" do
      merged = Array.new(2) { create_image }
      failed = Array.new(2) { create_image("other", filename: "pasta.jpg") }
      dish = create(:menu_dish)
      dish.images << failed[1]
      allow_any_instance_of(Image).to receive(:deleted!).and_wrap_original do |original| # rubocop:disable RSpec/AnyInstance
        original.receiver.filename == "pasta.jpg" ? raise("boom") : original.call
      end

      expect { run }.to raise_error("boom")

      expect(active?(*merged)).to eq([true, false])
      expect(active?(*failed)).to all(be(true))
      expect(dish.reload.images).to eq([failed[1]])
    end
  end
end
