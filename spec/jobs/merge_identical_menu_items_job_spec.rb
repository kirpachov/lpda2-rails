# frozen_string_literal: true

require "rails_helper"

RSpec.describe MergeIdenticalMenuItemsJob, type: :job do
  it "calls CleanupDatabase::MergeIdenticalMenuItems.run! and actually makes changes" do
    allow(CleanupDatabase::MergeIdenticalMenuItems).to receive(:run!).and_return({})
    described_class.perform_async
    described_class.perform_one
    expect(CleanupDatabase::MergeIdenticalMenuItems).to have_received(:run!).with(dry_run: false).once
  end
end
