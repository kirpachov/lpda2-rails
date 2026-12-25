# frozen_string_literal: true

require "rails_helper"

RSpec.describe Menu::AdjustAllCategoryRoots, type: :interaction do
  subject(:call) { described_class.run(dry_run: false) }

  # menu > starters > cold > raw
  #      > mains
  # other_menu > other_child
  let!(:menu) { create(:menu_category) }
  let!(:starters) { create(:menu_category, parent: menu, visibility: nil) }
  let!(:mains) { create(:menu_category, parent: menu, visibility: nil) }
  let!(:cold) { create(:menu_category, parent: starters, visibility: nil) }
  let!(:raw) { create(:menu_category, parent: cold, visibility: nil) }
  let!(:other_menu) { create(:menu_category) }
  let!(:other_child) { create(:menu_category, parent: other_menu, visibility: nil) }

  let(:right_roots) do
    {
      menu.id => nil, starters.id => menu.id, mains.id => menu.id, cold.id => menu.id, raw.id => menu.id,
      other_menu.id => nil, other_child.id => other_menu.id
    }
  end

  def roots
    Menu::Category.order(:id).pluck(:id, :root_id).to_h
  end

  # Everything a save could touch, except root_id and updated_at.
  def other_columns
    Menu::Category.order(:id).pluck(:id, :parent_id, :index, :status, :menu_visibility_id)
  end

  def updated_at_of(categories)
    categories.order(:id).pluck(:id, :updated_at)
  end

  # A dry run prints its report: capturing it here keeps it out of the spec output.
  def dry_run(params = {})
    result = nil
    expect { result = described_class.run(params) }.to output(/dry run mode/).to_stdout
    result
  end

  context "when checking mock data" do
    it { expect(roots).to eq right_roots }
  end

  context "when every root_id is right" do
    it "changes nothing" do
      expect { call }.not_to(change { [roots, other_columns, updated_at_of(Menu::Category.all)] })
      expect(call).to be_valid
      expect(call.result).to eq []
    end

    it "finds nothing in a dry run" do
      expect { described_class.run }.to output(/wrong root_id \(0\)/).to_stdout
      expect(dry_run.result).to eq []
    end
  end

  context "when some categories have a wrong root_id" do
    let(:wrong_ids) { [cold, raw, mains, other_menu].map(&:id) }

    before do
      cold.update_column(:root_id, other_menu.id) # the root of another tree
      raw.update_column(:root_id, starters.id) # a category above it that is not the root
      mains.update_column(:root_id, nil) # a sub-category without root
      other_menu.update_column(:root_id, menu.id) # a root category with a root
    end

    context "with dry_run: false" do
      it "sets the right root_id on every category" do
        expect { call }.to change { roots }.to(right_roots)
        expect(call).to be_valid
      end

      it "returns the ids of the categories that were wrong" do
        expect(call.result).to match_array(wrong_ids)
      end

      it "changes nothing but root_id" do
        expect { call }.not_to(change { other_columns })
      end

      it "does not save the categories that were already right" do
        expect { call }.not_to(change { updated_at_of(Menu::Category.where.not(id: wrong_ids)) })
      end

      it "prints nothing" do
        expect { call }.not_to output.to_stdout
      end

      it "finds nothing left to fix when it runs again" do
        call

        expect(described_class.run!(dry_run: false)).to eq []
        expect(dry_run.result).to eq []
      end
    end

    context "in dry run mode, which is the default" do
      it "returns the ids of the categories that are wrong" do
        call = dry_run

        expect(call).to be_valid
        expect(call.result).to match_array(wrong_ids)
      end

      it "changes nothing in the database" do
        expect { dry_run }.not_to(change { [roots, other_columns, updated_at_of(Menu::Category.all)] })
      end

      it "does the same with dry_run: true" do
        expect { dry_run(dry_run: true) }.not_to(change { [roots, other_columns, updated_at_of(Menu::Category.all)] })
        expect(dry_run(dry_run: true).result).to match_array(wrong_ids)
      end

      it "prints how many categories are wrong, with their ids" do
        expect { described_class.run }
          .to output(/wrong root_id \(4\)\.\nSome of them: #{wrong_ids.sort.join(", ")}$/).to_stdout
      end

      it "logs the report too" do
        allow(Rails.logger).to receive(:warn)

        dry_run

        expect(Rails.logger).to have_received(:warn).with(/dry run mode.*wrong root_id \(4\)/m)
      end

      it "leaves everything to fix to a run with dry_run: false" do
        dry_run

        expect(call.result).to match_array(wrong_ids)
        expect(roots).to eq right_roots
      end

      context "when more than 10 categories are wrong" do
        let!(:more) { create_list(:menu_category, 7, parent: other_menu, visibility: nil) }
        let(:all_wrong_ids) { (wrong_ids + more.map(&:id)).sort }

        before { Menu::Category.where(id: more).update_all(root_id: menu.id) }

        it "returns them all, but prints only the first 10 ids" do
          expect { described_class.run }
            .to output(/wrong root_id \(11\)\.\nSome of them: #{all_wrong_ids.first(10).join(", ")}$/).to_stdout
          expect(dry_run.result).to eq all_wrong_ids
        end
      end
    end
  end

  context "when the sub-categories have been reordered and their root_id is wrong" do
    before do
      mains.move(0)
      [starters, mains].each { |category| category.update_column(:root_id, other_menu.id) }
    end

    it "fixes root_id and keeps the order" do
      expect { call }.not_to(change { Menu::Category.where(parent_id: menu.id).order(:index).pluck(:id, :index) })
      expect(Menu::Category.where(parent_id: menu.id).order(:index).pluck(:id)).to eq [mains.id, starters.id]
      expect(roots).to eq right_roots
    end
  end

  context "when a deleted category has a wrong root_id" do
    let!(:deleted) { create(:menu_category, parent: starters, visibility: nil, status: "deleted") }

    before { deleted.update_column(:root_id, other_menu.id) }

    it "is reported by a dry run" do
      expect(dry_run.result).to eq [deleted.id]
    end

    it "is fixed too" do
      expect { call }.to change { deleted.reload.root_id }.from(other_menu.id).to(menu.id)
    end
  end

  # Everything runs in one transaction: a category that cannot be saved stops the run, and the ones fixed before it
  # go back to how they were.
  context "when a category with a wrong root_id is not valid" do
    before do
      mains.update_column(:root_id, nil)
      cold.update_columns(root_id: other_menu.id, price: -1)
    end

    it "is reported by a dry run, which does not save anything" do
      expect(dry_run.result).to contain_exactly(mains.id, cold.id)
    end

    it "raises with dry_run: false, and fixes nothing" do
      expect { call }.to raise_error(ActiveRecord::RecordInvalid, /Price/).and(not_change { roots })
    end
  end
end
