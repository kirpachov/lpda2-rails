# frozen_string_literal: true

require "rails_helper"

RSpec.describe DeleteDuplicatedMenuItemsJob, type: :job do
  it "calls CleanupDatabase::DeleteDuplicatedMenuItems.run! and actually makes changes" do
    allow(CleanupDatabase::DeleteDuplicatedMenuItems).to receive(:run!).and_return({})
    described_class.perform_async
    described_class.perform_one
    expect(CleanupDatabase::DeleteDuplicatedMenuItems).to have_received(:run!).with(dry_run: false).once
  end

  # it "is scheduled" do
  #   schedule = YAML.load_file(Rails.root.join("config/schedule.yml"))
  #   expect(schedule.values.pluck("class")).to include(described_class.name)
  # end
end
