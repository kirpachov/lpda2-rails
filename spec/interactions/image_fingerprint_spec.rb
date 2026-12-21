# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImageFingerprint, type: :interaction do
  def create_image(content = "same", filename: "pizza.jpg", content_type: "image/jpeg", **attrs)
    create(:image, filename:, **attrs).tap do |image|
      image.attached_image.attach(io: StringIO.new(content), filename:, content_type:, identify: false)
    end
  end

  def fingerprint(image, **options)
    described_class.run!(image:, **options)
  end

  let(:image) { create_image }

  it "is equal for images with same file, filename, content type and status" do
    expect(fingerprint(image)).to be_present
    expect(fingerprint(image)).to eq(fingerprint(create_image(filename: "PIZZA.jpg")))
  end

  it "is different when anything is different" do
    others = [create_image("diff"), create_image(filename: "pasta.jpg"), create_image(content_type: "image/png"),
              create_image(status: "deleted"), create_image(key: "email_images_logo")]

    expect([image, *others].map { |item| fingerprint(item) }.uniq.size).to eq(6)
  end

  it "ignores the filename when asked to" do
    other = create_image(filename: "pasta.jpg")

    expect(fingerprint(image, match_filename: false)).to eq(fingerprint(other, match_filename: false))
  end

  it "is nil when the image has no file, or the file is missing" do
    image.attached_image.blob.then { |blob| blob.service.delete(blob.key) }

    expect(fingerprint(image)).to be_nil
    expect(fingerprint(create(:image))).to be_nil
  end
end
