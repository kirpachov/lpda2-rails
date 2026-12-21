# frozen_string_literal: true

require "rails_helper"

RSpec.describe V1::Admin::Menu::DishesController do
  include_context CONTROLLER_UTILS_CONTEXT
  include_context CONTROLLER_AUTHENTICATION_CONTEXT
  include_context TESTS_OPTIMIZATIONS_CONTEXT

  let(:instance) { described_class.new }

  describe "#create" do
    let(:default_params) { {} }

    it { expect(instance).to respond_to(:create) }

    it do
      expect(subject).to route(:post, "/v1/admin/menu/dishes").to(format: :json, action: :create,
                                                                  controller: "v1/admin/menu/dishes")
    end

    def req(params = default_params)
      post :create, params:
    end

    context "when user is not authenticated" do
      before { req(name: Faker::Lorem.sentence) }

      it_behaves_like UNAUTHORIZED
    end

    context "[user is authenticated]" do
      before do
        authenticate_request(user: create(:user))
      end

      it { expect(req).to be_successful }

      it { expect { req(description: "desc") }.to change(Menu::Dish, :count).by(1) }

      context "when category_id is provided but indexes are messed up (example taken from actual bug in production)" do
        let(:dishes) { create_list(:menu_dish, 3) }
        let(:category) { create(:menu_category) }

        let(:default_params) do
          { category_id: category.id }
        end

        before do
          dishes.each do |dish|
            category.dishes << dish
          end

          Menu::DishesInCategory.all.order(:id)[0].update(index: 0)
          # missing index: 1 !
          Menu::DishesInCategory.all.order(:id)[1].update(index: 2)
          Menu::DishesInCategory.all.order(:id)[2].update(index: 3)
        end

        it { expect { req }.not_to raise_error }

        it do
          expect { req }.to change(Menu::Dish, :count).by(1)
            .and(change(Menu::DishesInCategory, :count).by(1))
        end
      end

      context "when category_id is provided but blank, should create dish without category (root dish)." do
        subject do
          req(category_id: "", description: "desc")
          parsed_response_body[:item]
        end

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: "desc")
        end

        it {
          subject
          expect(response).to be_successful
        }

        it { expect { subject }.to change { Menu::Dish.count }.by(1) }
        it { expect { subject }.to change { Menu::DishesInCategory.count }.by(1) }
        it { expect { subject }.to change { Menu::DishesInCategory.where(menu_category_id: nil).count }.by(1) }
      end

      context "when category_id is present, should create dish as category child" do
        subject do
          req(category_id: category.id, description: "desc")
          parsed_response_body[:item]
        end

        let(:category) { create(:menu_category) }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: "desc")
          expect(response).to be_successful
        end

        it { expect { subject }.to change { Menu::Dish.count }.by(1) }
        it { expect { subject }.to change { Menu::DishesInCategory.count }.by(1) }
        it { expect { subject }.to change { Menu::DishesInCategory.where(menu_category_id: category.id).count }.by(1) }
      end

      context "when creating new dish with {description: <string>}" do
        subject { parsed_response_body[:item] }

        before { req(description: "desc") }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: "desc")
          expect(response).to be_successful
        end
      end

      it { expect { req(price: 15) }.to change(Menu::Dish, :count).by(1) }

      context "when creating new dish with {price: 15}" do
        subject { parsed_response_body[:item] }

        before { req(price: 15) }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: nil)
          is_expected.to include(price: 15.0)
          expect(response).to be_successful
        end
      end

      it { expect { req(price: 15.7) }.to change(Menu::Dish, :count).by(1) }

      context "when creating new dish with {price: 15.7}" do
        subject { parsed_response_body[:item] }

        before { req(price: 15.7) }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: nil)
          is_expected.to include(price: 15.7)
          expect(response).to be_successful
        end
      end

      it { expect { req(price: "15.7") }.to change(Menu::Dish, :count).by(1) }

      context 'when creating new dish with {price: "15.7"}' do
        subject { parsed_response_body[:item] }

        before { req(price: "15.7") }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: nil)
          is_expected.to include(price: 15.7)
          expect(response).to be_successful
        end
      end

      it { expect { req(name: "wassa") }.to change(Menu::Dish, :count).by(1) }

      context "when creating new dish with {name: <string>}" do
        subject { parsed_response_body[:item] }

        before { req(name: "wassa") }

        it do
          is_expected.to include(description: nil)
          is_expected.to include(name: "wassa")
          expect(response).to be_successful
        end
      end

      it { expect { req }.to change(Menu::Dish, :count).by(1) }

      context "when creating new dish with {}" do
        subject { parsed_response_body[:item] }

        before { req }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: nil)
          expect(response).to be_successful
        end
      end

      it { expect { req(name: "wassa", description: "bratan") }.to change(Menu::Dish, :count).by(1) }

      context "when creating new dish with {name: <name>, description: <description>}" do
        subject { parsed_response_body[:item] }

        before { req(name: "wassa", description: "bratan") }

        it do
          is_expected.to include(name: "wassa")
          is_expected.to include(description: "bratan")
          expect(response).to be_successful
        end
      end

      context %(when creating new dish with {name: {it: "wassa-it", en: "wassa-en"}) do
        subject { parsed_response_body[:item] }

        before do
          req(name: { it: "wassa-it", en: "wassa-en" }, description: { it: "bratan-it", en: "bratan-en" })
        end

        it do
          expect(subject).to include(translations: Hash)
          expect(subject[:translations]).to include(name: Hash)
          expect(subject.dig(:translations, :name)).to include(en: "wassa-en")
          expect(subject.dig(:translations, :name)).to include(it: "wassa-it")
          expect(subject.dig(:translations, :description)).to include(it: "bratan-it")
          expect(subject.dig(:translations, :description)).to include(en: "bratan-en")
        end
      end
    end
  end
end
