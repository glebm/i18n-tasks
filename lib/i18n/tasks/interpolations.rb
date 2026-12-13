# frozen_string_literal: true

module I18n::Tasks
  module Interpolations
    class << self
      attr_accessor :variable_regex
    end
    @variable_regex = /(?<!%)%{[^}]+}/

    # @return [Siblings] a forest whose roots are the locales.
    #   Adapter for {#inconsistent_interpolations_locale_forest}, which new code should use.
    def inconsistent_interpolations(locales: nil, base_locale: nil)
      inconsistent_interpolations_locale_forest(locales: locales, base_locale: base_locale).to_siblings.tap do |forest|
        forest.each { |root| root.data[:type] = :inconsistent_interpolations }
      end
    end

    # @return [Data::LocaleForest] per locale other than the base locale, the keys whose interpolation variables
    #   differ from those of the base locale.
    def inconsistent_interpolations_locale_forest(locales: nil, base_locale: nil) # rubocop:disable Metrics/AbcSize
      locales ||= self.locales
      base_locale ||= self.base_locale
      base_tree = locale_tree_view(base_locale)
      trees = (locales - [base_locale]).to_h { |locale| [locale, locale_tree_view(locale)] }
      result = Data::LocaleForest.new
      plural_keys = Set.new
      plural_nodes(base_tree) do |base_node|
        # skip the locale root itself
        next unless base_node.parent?

        group_key = base_node.full_key(root: false)
        base_node.children.each { |form| plural_keys << "#{group_key}.#{form.key}" }
        next if ignore_key?(group_key, :inconsistent_interpolations)

        trees.each do |locale, tree|
          inconsistent_plural_forms(locale, base_node, tree[group_key]).each do |form|
            key = "#{group_key}.#{form.key}"
            next if ignore_key?(key, :inconsistent_interpolations)

            result.fetch_or_create(locale)[key] = form.derive
          end
        end
      end

      base_tree.key_values(root: false).each do |key, value|
        next if plural_keys.include?(key)
        next if !value.is_a?(String) || ignore_key?(key, :inconsistent_interpolations)

        base_vars = interpolation_variables(value)
        trees.each do |locale, tree|
          node = tree[key]
          next unless node&.value.is_a?(String)

          result.fetch_or_create(locale)[key] = node.derive if base_vars != interpolation_variables(node.value)
        end
      end
      result
    end

    COUNT_VARIABLE = "%{count}"
    # The forms that are used for at most one count when the locale has no plural rule in rails-i18n.
    SINGLE_COUNT_PLURAL_FORMS = %w[zero one two 0 1].freeze

    # Plural forms are compared as a group, because a locale has different forms than the base locale, and its forms
    # cover different counts: the Russian `one` is used for 1, 21, 31, ..., so it needs `%{count}` even when the
    # English `one` spells the number out. A form may only use the variables of the base forms, and must keep the
    # variables of the same base form. A form the base locale does not have must keep the variables of `other` if it
    # is used for several counts, and only those of every base form if it is used for at most one, like the Arabic
    # `two` ("twice"), which drops a count variable such as `%{friendly_count}` as the English `one` does. It may
    # drop `%{count}` if it is used for at most one count, and must have it if it is used for several. The counts each
    # form is used for come from the locale's rule in rails-i18n.
    #
    # Keys that are not plural forms in the translated group have no base form to compare with, and are skipped.
    #
    # @return [Array<I18n::Tasks::Data::Tree::Node>] the inconsistent forms of `node`
    def inconsistent_plural_forms(locale, base_node, node)
      return [] unless node&.children?

      base_forms = base_node.children.to_h { |form| [form.key, interpolation_variables(form.value)] }
      base_vars = base_forms.values.reduce(Set.new, :|)
      forms = node.children.select { |form| form.leaf? && plural_suffix?(form.key) && form.value.is_a?(String) }
      form_counts = plural_form_counts(locale, node.children.map(&:key))
      forms.select do |form|
        vars = interpolation_variables(form.value)
        several = several_plural_counts?(form_counts, form.key)
        missing_form_vars = several ? base_forms["other"] : base_forms.values.reduce(:&)
        required = (base_forms[form.key] || missing_form_vars || base_vars) - [COUNT_VARIABLE]
        required << COUNT_VARIABLE if several && base_vars.include?(COUNT_VARIABLE)
        !vars.subset?(base_vars) || !required.subset?(vars)
      end
    end

    def several_plural_counts?(form_counts, form_key)
      return !SINGLE_COUNT_PLURAL_FORMS.include?(form_key) if form_counts.nil?

      form_counts.fetch(form_key, 0) > 1
    end

    def interpolation_variables(value)
      value.is_a?(String) ? Set.new(value.scan(I18n::Tasks::Interpolations.variable_regex)) : Set.new
    end

    # @return [Siblings] a forest whose roots are the locales.
    #   Adapter for {#reserved_interpolations_locale_forest}, which new code should use.
    def reserved_interpolations(locales: nil)
      reserved_interpolations_locale_forest(locales: locales).to_siblings.tap do |forest|
        forest.each { |root| root.data[:type] = :inconsistent_interpolations }
      end
    end

    # @return [Data::LocaleForest] per locale, the keys whose values use reserved interpolation variables.
    #   Each node's value is the list of those variables.
    def reserved_interpolations_locale_forest(locales: nil)
      locales ||= self.locales
      locales.each_with_object(Data::LocaleForest.new) do |locale, result|
        # Selects the leaves themselves rather than looking them up by key: a key such as `nested.` (a "" segment)
        # resolves to its parent.
        tree = locale_tree_view(locale).select_keys(root: false) do |_key, node|
          node.value.is_a?(String) && node.value.match?(::I18n.reserved_keys_pattern)
        end
        next if tree.empty?

        tree.leaves { |node| node.value = node.value.scan(::I18n.reserved_keys_pattern).flatten }
        result[locale] = tree
      end
    end
  end
end
