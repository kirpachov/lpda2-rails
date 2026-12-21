# frozen_string_literal: true

require "rails_helper"

RSpec.describe V1::Admin::Menu::IngredientsController, type: :controller do
  include_context CONTROLLER_UTILS_CONTEXT
  include_context CONTROLLER_AUTHENTICATION_CONTEXT
  include_context TESTS_OPTIMIZATIONS_CONTEXT

  let(:instance) { described_class.new }

  describe "#index" do
    it { expect(instance).to respond_to(:index) }

    it do
      expect(subject).to route(:get, "/v1/admin/menu/ingredients").to(format: :json, action: :index,
                                                                      controller: "v1/admin/menu/ingredients")
    end

    def req(params = {})
      get :index, params:
    end

    context "when user is not authenticated" do
      before { req }

      it_behaves_like UNAUTHORIZED
    end

    context "[user is authenticated]" do
      before do
        authenticate_request(user: create(:user))
      end

      it { expect(req).to be_successful }

      context "when there are no ingredients" do
        before { req }

        it do
          expect(parsed_response_body).to include(items: [])
          expect(parsed_response_body).to include(metadata: Hash)
        end
      end

      context "when there are some ingredients" do
        before do
          create_list(:menu_ingredient, 5)
          req
        end

        it do
          expect(parsed_response_body).to include(items: Array)
          expect(parsed_response_body).to include(metadata: Hash)
          expect(parsed_response_body[:items].size).to eq(5)
        end

        context "checking items structure" do
          subject { parsed_response_body[:items].sample }

          it do
            is_expected.to include(id: Integer)
            is_expected.to include(name: String)
            is_expected.to include(description: String)
          end
        end
      end

      context "when ingredients have image" do
        before do
          create(:menu_ingredient).image = create(:image, :with_attached_image)
          req
        end

        context "checking image structure" do
          subject { parsed_response_body[:items].sample[:image] }

          it do
            is_expected.to include(id: Integer)
            is_expected.to include(url: String)
            is_expected.to include(filename: String)
          end
        end
      end

      context "when filtering by name" do
        let(:name) { "first" }
        let!(:menu_ingredient) { create(:menu_ingredient, name:, description: nil) }

        before do
          create(:menu_ingredient, name: "second", description: nil)
        end

        context "checking mock data" do
          it do
            expect(Menu::Ingredient.count).to eq(2)
            expect(Menu::Ingredient.where_name(name).count).to eq(1)
          end
        end

        context "when filtering by name {query: <name>}" do
          subject { parsed_response_body[:items] }

          before { req(query: name) }

          it do
            is_expected.to be_an(Array)
            is_expected.to include(include(id: menu_ingredient.id))
            expect(subject.size).to eq 1
          end
        end
      end

      context "when filtering by description" do
        let(:description) { "first" }
        let!(:menu_ingredient) { create(:menu_ingredient, name: nil, description:) }

        before do
          create(:menu_ingredient, name: nil, description: "second")
        end

        context "checking mock data" do
          it do
            expect(Menu::Ingredient.count).to eq(2)
            expect(Menu::Ingredient.where_description(description).count).to eq(1)
          end
        end

        context "when filtering by description {query: <description>}" do
          subject { parsed_response_body[:items] }

          before { req(query: description) }

          it do
            is_expected.to be_an(Array)
            is_expected.to include(include(id: menu_ingredient.id))
            expect(subject.size).to eq 1
          end
        end
      end

      context "when not filtering by status" do
        subject do
          req
          parsed_response_body[:items]
        end

        before do
          Menu::Ingredient.delete_all
          create(:menu_ingredient, status: :active)
          create(:menu_ingredient, status: :deleted)
        end

        it do
          expect(Menu::Ingredient.count).to eq 2
          expect(Menu::Ingredient.visible.count).to eq 1
          expect(subject.size).to eq 1
          expect(subject).to all(include(status: "active"))
          expect(response).to be_successful
        end
      end

      context "when filtering by status {status: :active}" do
        subject do
          req(status: :active)
          parsed_response_body[:items]
        end

        before do
          Menu::Ingredient.delete_all
          create(:menu_ingredient, status: :active)
          create(:menu_ingredient, status: :deleted)
        end

        it do
          expect(Menu::Ingredient.count).to eq 2
          expect(Menu::Ingredient.visible.count).to eq 1
          expect(subject.size).to eq 1
          expect(subject.first[:status]).to eq "active"
        end
      end

      context "when filtering by status {status: :deleted}" do
        subject do
          req(status: :deleted)
          parsed_response_body[:items]
        end

        before do
          Menu::Ingredient.delete_all
          create(:menu_ingredient, status: :active)
          create(:menu_ingredient, status: :deleted)
        end

        it do
          expect(Menu::Ingredient.count).to eq 2
          expect(Menu::Ingredient.visible.count).to eq 1
          is_expected.to be_empty
        end
      end

      context "when providing {avoid_associated_dish_id: <DishId>}" do
        let(:dish) { create(:menu_dish) }

        before do
          create_list(:menu_ingredient, 3)
          dish.ingredients = [Menu::Ingredient.all.sample]
          req(avoid_associated_dish_id: dish.id)
          create(:menu_dish).ingredients = Menu::Ingredient.all
        end

        it do
          expect(response).to have_http_status(:ok)
          expect(parsed_response_body).not_to include(message: String)
          expect(parsed_response_body[:items].count).to eq 2
        end
      end

      context "when providing {associated_dish_id: <DishId>}" do
        let(:dish) { create(:menu_dish) }

        before do
          create_list(:menu_ingredient, 3)
          dish.ingredients = [Menu::Ingredient.all.sample]
          req(associated_dish_id: dish.id)
          create(:menu_dish).ingredients = Menu::Ingredient.all
        end

        it do
          expect(response).to have_http_status(:ok)
          expect(parsed_response_body).not_to include(message: String)
          expect(parsed_response_body[:items].count).to eq 1
          expect(parsed_response_body.dig(:items, 0, :id)).to eq dish.ingredients.first.id
        end
      end
    end
  end

  describe "#show" do
    let(:menu_ingredient) { create(:menu_ingredient) }

    it { expect(instance).to respond_to(:show) }

    it {
      expect(subject).to route(:get, "/v1/admin/menu/ingredients/1").to(format: :json, action: :show,
                                                                        controller: "v1/admin/menu/ingredients", id: 1)
    }

    def req(id, params = {})
      get :show, params: params.merge(id:)
    end

    context "when user is not authenticated" do
      before { req(menu_ingredient.id) }

      it_behaves_like UNAUTHORIZED
    end

    context "[user is authenticated]" do
      before do
        authenticate_request(user: create(:user))
      end

      it { expect(req(menu_ingredient.id)).to be_successful }

      context "when item does not exist" do
        subject { response }

        before { req(999_999_999) }

        it_behaves_like NOT_FOUND
      end

      context "when item exists" do
        subject { parsed_response_body[:item] }

        before { req(menu_ingredient.id) }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(name: menu_ingredient.name)
          is_expected.to include(description: menu_ingredient.description)
        end
      end
    end
  end

  describe "#update" do
    let(:menu_ingredient) { create(:menu_ingredient) }

    it { expect(instance).to respond_to(:update) }

    it {
      expect(subject).to route(:patch, "/v1/admin/menu/ingredients/22").to(format: :json, action: :update,
                                                                           controller: "v1/admin/menu/ingredients", id: 22)
    }

    def req(id, params = {})
      patch :update, params: params.merge(id:)
    end

    context "when user is not authenticated" do
      before { req(menu_ingredient.id, name: Faker::Lorem.sentence) }

      it_behaves_like UNAUTHORIZED
    end

    context "[user is authenticated]" do
      before do
        authenticate_request(user: create(:user))
      end

      it { expect(req(menu_ingredient.id)).to be_successful }

      context 'can remove image with {image: "null"}' do
        subject do
          req(ingredient.id, image: "null")
          parsed_response_body[:item]
        end

        let!(:ingredient) { create(:menu_ingredient, :with_image_with_attachment) }

        it { expect { subject }.to change { ingredient.reload.image }.to(nil) }
        it { expect { subject }.not_to(change { Image.count }) }

        it "returns 200" do
          subject
          expect(parsed_response_body).not_to include(message: String)
          expect(response).to have_http_status(:ok)
        end
      end

      context "can remove image with {image: nil}" do
        subject do
          req(ingredient.id, image: nil)
          parsed_response_body[:item]
        end

        let!(:ingredient) { create(:menu_ingredient, :with_image_with_attachment) }

        it { expect { subject }.to change { ingredient.reload.image }.to(nil) }
        it { expect { subject }.not_to(change { Image.count }) }

        it "returns 200" do
          subject
          expect(parsed_response_body).not_to include(message: String)
          expect(response).to have_http_status(:ok)
        end
      end

      context "can update image with {image: File}" do
        subject do
          req(ingredient.id, image: fixture_file_upload("cat.jpeg", "image/jpeg"))
          response
        end

        let!(:ingredient) { create(:menu_ingredient, :with_image_with_attachment) }

        it { expect { subject }.to change { Image.count }.by(1) }
        it { expect { subject }.to change { ingredient.reload.image }.to(an_instance_of(Image)) }
      end

      context "when item does not exist" do
        subject { response }

        before { req(999_999_999) }

        it_behaves_like NOT_FOUND
      end

      context "when updating name {name: <string>}" do
        subject { parsed_response_body[:item] }

        let(:new_name) { Faker::Lorem.sentence }

        before { req(menu_ingredient.id, name: new_name, description: "desc") }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(name: new_name)
          is_expected.to include(description: "desc")
          expect(response).to be_successful
        end
      end

      context "when updating description {description: <string>}" do
        subject { parsed_response_body[:item] }

        let(:new_description) { Faker::Lorem.sentence }

        before { req(menu_ingredient.id, description: new_description, name: "wassa") }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(description: new_description)
          is_expected.to include(name: "wassa")
          expect(response).to be_successful
        end
      end

      context "when setting name to nil {name: nil}" do
        subject { parsed_response_body[:item] }

        before { req(menu_ingredient.id, name: nil) }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(name: nil)
          expect(response).to be_successful
        end
      end

      context "when setting description to nil {description: nil}" do
        subject { parsed_response_body[:item] }

        before { req(menu_ingredient.id, description: nil) }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(description: nil)
          expect(response).to be_successful
        end
      end

      context "when setting name with hash {name: {<locale>: <string>}}" do
        subject { parsed_response_body[:item] }

        let(:new_name) { Faker::Lorem.sentence }

        before { req(menu_ingredient.id, name: { en: new_name }) }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(name: new_name)
          expect(response).to be_successful
        end
      end

      context "when setting description with hash {description: {<locale>: <string>}}" do
        subject { parsed_response_body[:item] }

        let(:new_description) { Faker::Lorem.sentence }

        before { req(menu_ingredient.id, description: { en: new_description }) }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(description: new_description)
          expect(response).to be_successful
        end
      end

      context "when setting name to nil with hash {name: {<locale>: nil}}" do
        subject { parsed_response_body[:item] }

        let(:menu_ingredient) { create(:menu_ingredient, name: "Ingredient name before") }

        before { req(menu_ingredient.id, name: { en: nil }) }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(name: nil)
          expect(response).to be_successful
        end
      end

      context "when setting name to nil with {name: nil}" do
        subject { parsed_response_body[:item] }

        let(:menu_ingredient) { create(:menu_ingredient, name: "Ingredient name before") }

        before { req(menu_ingredient.id, name: nil) }

        it do
          is_expected.to include(id: menu_ingredient.id)
          is_expected.to include(name: nil)
          expect(response).to be_successful
        end
      end
    end
  end

  describe "#create" do
    it { expect(instance).to respond_to(:create) }

    it {
      expect(subject).to route(:post, "/v1/admin/menu/ingredients").to(format: :json, action: :create,
                                                                       controller: "v1/admin/menu/ingredients")
    }

    def req(params = {})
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

      context "should include translations" do
        subject { parsed_response_body[:item] }

        before { req(name: "test") }

        it do
          expect(subject).to include(translations: Hash)
          expect(subject[:translations]).to include(name: Hash)
          expect(subject.dig(:translations, :name)).to include(en: "test")
        end
      end

      context "if providing name as JSON-encoded string in two languages" do
        subject do
          req(name: { it: "italian", en: "english" }.to_json)
          response
        end

        it "request should create a allergen" do
          expect { subject }.to change(Menu::Ingredient, :count).by(1)
          expect(Menu::Ingredient.count).to eq 1
        end

        it { is_expected.to have_http_status(:ok) }

        context "response[:item]" do
          subject do
            req(name: { it: "italian", en: "english" }.to_json)
            parsed_response_body[:item]
          end

          it { is_expected.to include(name: "english") }
        end
      end

      context "passing {image: File}" do
        subject do
          req(image: fixture_file_upload("cat.jpeg", "image/jpeg"))
          response
        end

        it { expect { subject }.to change { Image.count }.by(1) }

        it do
          subject
          expect(parsed_response_body[:item]).to include(image: Hash)
        end

        it do
          subject
          expect(response).to have_http_status(:ok)
        end
      end

      it { expect { req(description: "desc") }.to change(Menu::Ingredient, :count).by(1) }

      context "when creating new ingredient with {description: <string>}" do
        subject { parsed_response_body[:item] }

        before { req(description: "desc") }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: "desc")
          expect(response).to be_successful
        end
      end

      it { expect { req(name: "wassa") }.to change(Menu::Ingredient, :count).by(1) }

      context "when creating new ingredient with {name: <string>}" do
        subject { parsed_response_body[:item] }

        before { req(name: "wassa") }

        it do
          is_expected.to include(description: nil)
          is_expected.to include(name: "wassa")
          expect(response).to be_successful
        end
      end

      it { expect { req }.to change(Menu::Ingredient, :count).by(1) }

      context "when creating new ingredient with {}" do
        subject { parsed_response_body[:item] }

        before { req }

        it do
          is_expected.to include(name: nil)
          is_expected.to include(description: nil)
          expect(response).to be_successful
        end
      end

      it { expect { req(name: "wassa", description: "bratan") }.to change(Menu::Ingredient, :count).by(1) }

      context "when creating new ingredient with {name: <name>, description: <description>}" do
        subject { parsed_response_body[:item] }

        before { req(name: "wassa", description: "bratan") }

        it do
          is_expected.to include(name: "wassa")
          is_expected.to include(description: "bratan")
          expect(response).to be_successful
        end
      end
    end
  end

  describe "#destroy" do
    let(:menu_ingredient) { create(:menu_ingredient) }

    it { expect(instance).to respond_to(:destroy) }

    it {
      expect(subject).to route(:delete, "/v1/admin/menu/ingredients/22").to(format: :json, action: :destroy,
                                                                            controller: "v1/admin/menu/ingredients", id: 22)
    }

    def req(id, params = {})
      delete :destroy, params: params.merge(id:)
    end

    context "when user is not authenticated" do
      before { req(menu_ingredient.id) }

      it_behaves_like UNAUTHORIZED
    end

    context "[user is authenticated]" do
      before do
        authenticate_request(user: create(:user))
      end

      it { expect(req(menu_ingredient.id)).to be_successful }

      context "when item does not exist" do
        subject { response }

        before { req(999_999_999) }

        it_behaves_like NOT_FOUND
      end

      it "does not delete item from database but update its status" do
        menu_ingredient

        expect { req(menu_ingredient.id) }.not_to(change { Menu::Ingredient.count })
        expect(Menu::Ingredient.find(menu_ingredient.id).status).to eq("deleted")
      end

      it do
        menu_ingredient

        expect { req(menu_ingredient.id) }.to change { Menu::Ingredient.visible.count }.by(-1)
      end

      context "when cannot delete record" do
        subject do
          req(menu_ingredient.id)
          response
        end

        before do
          menu_ingredient
          allow_any_instance_of(Menu::Ingredient).to receive(:deleted!).and_return(false)
        end

        it { expect { subject }.not_to(change { Menu::Ingredient.visible.count }) }

        it do
          is_expected.to have_http_status(:unprocessable_entity)
          is_expected.not_to be_successful
        end
      end

      context "when record deletion raises error" do
        subject do
          req(menu_ingredient.id)
          response
        end

        before do
          menu_ingredient
          allow_any_instance_of(Menu::Ingredient).to receive(:deleted!).and_raise(ActiveRecord::RecordInvalid)
        end

        it { expect { subject }.not_to(change { Menu::Ingredient.visible.count }) }

        it do
          is_expected.to have_http_status(:unprocessable_entity)
          is_expected.not_to be_successful
        end
      end

      context "when item exists" do
        subject { parsed_response_body }

        before { req(menu_ingredient.id) }

        it do
          expect(response).to be_successful
          is_expected.to eq({})
        end
      end
    end
  end

  describe "#copy" do
    subject { req(ingredient.id) }

    let!(:ingredient) { create(:menu_ingredient) }

    it { expect(instance).to respond_to(:copy) }

    it {
      expect(subject).to route(:post, "/v1/admin/menu/ingredients/22/copy").to(format: :json, action: :copy,
                                                                               controller: "v1/admin/menu/ingredients", id: 22)
    }

    def req(id, params = {})
      post :copy, params: params.merge(id:)
    end

    context "when user is not authenticated" do
      before { req(ingredient.id, name: Faker::Lorem.sentence) }

      it_behaves_like UNAUTHORIZED
    end

    context "[user is authenticated]" do
      before do
        authenticate_request(user: create(:user))
      end

      it do
        is_expected.to be_successful
        is_expected.to have_http_status(:ok)
      end

      it { expect { subject }.to change { Menu::Ingredient.count }.by(1) }

      context "when item does not exist" do
        subject { response }

        before { req(999_999_999) }

        it_behaves_like NOT_FOUND
      end

      context "if ingredient has image" do
        let!(:image) { create(:image, :with_attached_image) }

        before { ingredient.image = image }

        it do
          expect(ingredient.image&.id).to eq(image.id)
          expect(ingredient.image&.id).to be_present
        end

        context 'and providing {copy_image: "full"}' do
          subject { req(ingredient.id, { copy_image: "full" }) }

          it do
            is_expected.to be_successful
            is_expected.to have_http_status(:ok)
          end

          it { expect { subject }.to change { Image.count }.by(1) }
          it { expect { subject }.to change { ImageToRecord.count }.by(1) }

          context "[after req]" do
            before { subject }

            let(:result) { Menu::Ingredient.find(parsed_response_body.dig(:item, :id)) }

            it do
              expect(parsed_response_body).to include(item: Hash)
              expect(result.image).to be_present
              expect(result.image&.id).not_to eq(image.id)
            end
          end
        end

        context 'and providing {copy_image: "link"}' do
          subject { req(ingredient.id, { copy_image: "link" }) }

          it { expect { subject }.not_to(change { Image.count }) }
          it { expect { subject }.to change { ImageToRecord.count }.by(1) }

          context "[after req]" do
            before { subject }

            let(:result) { Menu::Ingredient.find(parsed_response_body.dig(:item, :id)) }

            it do
              expect(result.image).to be_present
              expect(result.image.id).to eq image.id
              expect(result.image.id).to eq ingredient.image.id
            end
          end
        end

        context 'and providing {copy_image: "none"}' do
          subject { req(ingredient.id, { copy_image: "none" }) }

          it { expect { subject }.not_to(change { Image.count }) }
          it { expect { subject }.not_to(change { ImageToRecord.count }) }

          context "[after req]" do
            before { subject }

            let(:result) { Menu::Ingredient.find(parsed_response_body.dig(:item, :id)) }

            it do
              expect(result.image).to be_nil
              expect(ingredient.image).to be_present
            end
          end
        end
      end
    end
  end
end
