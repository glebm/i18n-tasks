# frozen_string_literal: true

require "i18n/tasks/scanners/prism_matchers/base_matcher"
require "i18n/tasks/scanners/prism_scanners/visitor"

module I18n::Tasks::Scanners::PrismMatchers
  # Port of {I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher} to Prism. Finds the keys of
  # `Model.human_attribute_name(:attr)` and `Model.model_name.human` called on a model constant.
  #
  # With `prism: "rails"`, the Prism scanner does this on its own (and also handles `self.class` and calls inside
  # the model), so this matcher is only needed with `prism: "ruby"`. Listing the legacy `RailsModelMatcher` in
  # `ast_matchers` selects this matcher in that mode.
  class RailsModelMatcher < BaseMatcher
    def messages
      %i[human_attribute_name human]
    end

    def match(node)
      case node.name
      when :human_attribute_name then human_attribute_name(node)
      when :human then model_name_human(node)
      end
    end

    private

    # User.human_attribute_name(:name) -> activerecord.attributes.user.name, or attributes.name
    # Product.human_attribute_name("status.active") -> activerecord.attributes.product/status.active, or ...
    # The same keys as the Rails mode, without following STI parent classes.
    def human_attribute_name(node)
      model = model_key(node.receiver)
      return unless model

      args, keywords = arguments(node)
      return unless args.size == 1 && keywords.empty?

      attribute = literal_string(args.first)
      return if attribute.nil? || attribute.empty?

      keys = I18n::Tasks::Scanners::PrismScanners::Visitor.human_attribute_name_keys([model], attribute)
      translation(keys.first, candidate_keys: keys.drop(1))
    end

    # User.model_name.human(count: 2) -> activerecord.models.user.other, or activerecord.models.user
    def model_name_human(node)
      model_name = node.receiver
      return unless model_name.is_a?(Prism::CallNode) && model_name.name == :model_name

      model = model_key(model_name.receiver)
      return unless model

      _args, keywords = arguments(node)
      plural = plural_count?(keywords)
      translation(
        "activerecord.models.#{model}.#{plural ? "other" : "one"}",
        candidate_keys: "activerecord.models.#{model}"
      )
    end

    # Like the Rails mode: `count: 1`, `count: :one` and no count are singular; other counts, including ones that
    # cannot be read statically (nil here), are plural.
    def plural_count?(keywords)
      return false unless keywords.key?("count")

      count = keywords["count"]
      count.is_a?(Integer) ? count > 1 : count != "one"
    end

    # Foo::Bar -> "foo/bar", like Rails' model_name.i18n_key
    def model_key(node)
      constant_name(node)&.delete_prefix("::")&.underscore
    end
  end
end
