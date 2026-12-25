# frozen_string_literal: true

module Menu
  class CopyCategory < ActiveInteraction::Base # rubocop:disable Metrics/ClassLength
    DEFAULT_COPY_IMAGES = "full"
    DEFAULT_COPY_DISHES = "full"
    DEFAULT_COPY_CHILDREN = "full"

    PERMITTED_KEYS = %i[old current_user parent_id copy_images copy_dishes copy_children].freeze

    # ACCEPTING:
    # old: Category, required
    # current_user: User, required
    #
    # parent_id: Integer | NullClass
    # copy_images: String, inclusion: [full, link, none]
    # copy_dishes: String, inclusion: [full, link, none]
    # copy_children: String, inclusion: [full, none]
    interface :params, methods: %i[[] merge! fetch each has_key?], default: {}

    validate :validate_params_keys
    validate :validate_copy_images
    validate :validate_copy_dishes
    validate :validate_copy_children
    validate :validate_parent_id
    validate :validate_current_user
    validate :validate_old

    DONT_COPY_ATTRIBUTES = %w[id member_id created_at updated_at secret index secret_desc menu_visibility_id].freeze

    attr_reader :new

    def execute
      ::Log::ModelChange.with_current_user(current_user) do
        @new = Category.new

        Category.transaction do
          raise ActiveRecord::Rollback unless do_copy_category &&
                                              do_copy_images &&
                                              do_copy_dishes &&
                                              do_copy_children
        end

        @new
      end
    end

    private

    def old
      params[:old]
    end

    def current_user
      params[:current_user]
    end

    def copy_images
      return DEFAULT_COPY_IMAGES if params[:copy_images].blank?

      params[:copy_images]
    end

    def validate_copy_images
      return if copy_images.in?(%w[full link none])

      errors.add(:copy_images, :inclusion, value: copy_images)
    end

    def copy_dishes
      return DEFAULT_COPY_DISHES if params[:copy_dishes].blank?

      params[:copy_dishes]
    end

    def validate_copy_dishes
      return if copy_dishes.in?(%w[full link none])

      errors.add(:copy_dishes, :inclusion, value: copy_dishes)
    end

    def copy_children
      return DEFAULT_COPY_CHILDREN if params[:copy_children].blank?

      params[:copy_children]
    end

    def validate_copy_children
      return if copy_children.in?(%w[full none])

      errors.add(:copy_children, :inclusion, value: copy_children)
    end

    def do_copy_category
      I18n.available_locales.each do |locale|
        Mobility.with_locale(locale) do
          @new.name = old.name
          @new.description = old.description
        end
      end

      @new.assign_attributes(old.attributes.except(*DONT_COPY_ATTRIBUTES))
      if params.key?(:parent_id)
        @new.parent = @parent
        @new.root = @parent&.root || @parent
      end
      @new.other = (old.other || {}).merge(copied_from: old.id)

      return true if @new.valid? && @new.save

      errors.merge!(@new.errors)
      false
    end

    def do_copy_images
      return true if copy_images.to_s == "none"

      images_to_copy.each do |old_image|
        if copy_images == "full"
          @new.images << old_image.copy!(current_user:)
        elsif copy_images == "link"
          @new.images << old_image
        end
      end

      true
    rescue ActiveRecord::RecordInvalid, ActiveInteraction::InvalidInteractionError => e
      errors.add(:base, "Cannot copy image: #{e.message}", details: e)
      false
    end

    def do_copy_dishes
      return true if copy_dishes.to_s == "none"

      dishes_to_copy.each do |old_dish|
        if copy_dishes == "full"
          @new.dishes << old_dish.copy!(
            current_user:,
            copy_images: "link",
            copy_ingredients: "link",
            copy_tags: "link",
            copy_allergens: "link"
          )
        elsif copy_dishes == "link"
          @new.dishes << old_dish
        end
      end

      true
    rescue ActiveRecord::RecordInvalid, ActiveInteraction::InvalidInteractionError => e
      errors.add(:base, "Cannot copy dish: #{e.message}", details: e)
      false
    end

    # NOTE: @new must never be inside the tree of `old`, otherwise @new itself is found among the
    #   sub-categories to copy and the copy never ends. validate_parent_id refuses that case.
    def do_copy_children
      return true if copy_children.to_s == "none"

      # debugger
      children_to_copy.each do |old_child|
        old_child.copy!(
          current_user:,
          copy_images: params[:copy_images],
          copy_dishes: params[:copy_dishes],
          copy_children: params[:copy_children],
          parent_id: @new.id
        )
      end

      true
    rescue ActiveRecord::RecordInvalid, ActiveInteraction::InvalidInteractionError => e
      errors.add(:base, "Cannot copy child category: #{e.message}", details: e)
      false
    end

    # Only images that are not deleted and that actually have a file.
    def images_to_copy
      old.images.visible.with_attached_image.includes(attached_image_attachment: :blob)
    end

    # Deleted dishes are kept in the DB (soft delete) but must not end up in the copy.
    # Keeping the same order the dishes have in the original category.
    def dishes_to_copy
      old.visible_menu_dishes.includes(:text_translations, :menu_ingredients, :menu_tags, :menu_allergens).order("menu_dishes_in_categories.index ASC, menu_dishes_in_categories.id ASC")
    end

    # Deleted sub-categories are kept in the DB (soft delete) but must not end up in the copy.
    def children_to_copy
      @children_to_copy ||= old.visible_children.includes(:text_translations).order(:index, :id)
    end

    ##################
    # Validations
    ##################
    def validate_params_keys
      actual_keys = params.keys.map(&:to_sym)
      return if (unknown_keys = (actual_keys - PERMITTED_KEYS)).empty?

      unknown_keys.each do |key, value|
        errors.add(:params, "Unknown key: #{key} with value: #{value}")
      end
    end

    # NOTE: find_by casts the value, so this check is looser than the old one on the type of parent_id:
    #   "12abc" is accepted as 12, and an Array is accepted too (the parent is then one of its ids).
    #   A deleted category is accepted as parent, as it was before.
    def validate_parent_id
      return if params[:parent_id].blank?
      # return if params[:parent_id].blank? || params[:parent_id].is_a?(Integer)
      # return if params[:parent_id].is_a?(String) && params[:parent_id].to_i.to_s == params[:parent_id]
      @parent = Menu::Category.find_by(id: params[:parent_id])

      if @parent.nil?
        errors.add(:parent_id, "must be an existing category. got: #{params[:parent_id]}")
        return
      end

      # When the sub-categories are copied too, the parent must be outside the tree of `old`.
      # Otherwise the new category is created inside the tree that is being copied: it is found among
      # the sub-categories to copy, gets copied into itself, and so on until SystemStackError.
      # With copy_children "none" nothing is copied below the new category, so any parent is fine.
      return if copy_children.to_s == "none" || !parent_inside_old?

      errors.add(
        :parent_id,
        "can't be the category being copied or one of its sub-categories, unless copy_children is 'none'. " \
        "got: #{params[:parent_id]}"
      )
    end

    # True when @parent is `old` itself or one of its sub-categories, at any level.
    def parent_inside_old?
      return false unless old.is_a?(::Menu::Category)

      seen_ids = []
      category = @parent
      while category && seen_ids.exclude?(category.id)
        return true if category.id == old.id

        seen_ids << category.id
        category = category.parent
      end

      false
    end

    def validate_current_user
      return if current_user.is_a?(User)

      errors.add(:current_user, "must be a User. got: #{current_user.class}")
    end

    def validate_old
      return if old.is_a?(::Menu::Category)

      errors.add(:old, "must be a Category. got: #{old.class}")
    end
  end
end
