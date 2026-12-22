# frozen_string_literal: true

require "bigdecimal/util"
require "set"
module I18n::Tasks::PluralKeys
  # Ref: http://cldr.unicode.org/index/cldr-spec/plural-rules
  CLDR_CATEGORY_KEYS = %w[zero one two few many other].freeze
  PLURAL_KEY_SUFFIXES = Set.new CLDR_CATEGORY_KEYS
  PLURAL_KEY_RE = /\.(?:#{CLDR_CATEGORY_KEYS * "|"})$/
  # Ref: https://unicode-org.github.io/cldr/ldml/tr35-numbers.html#Explicit_0_1_rules
  EXPLICIT_0_1 = %w[0 1].freeze

  # Turns the groups of plural forms into leaves with a Hash value, in place.
  # @param tree [::I18n::Tasks::Data::Tree::Siblings]
  # @yieldparam node [::I18n::Tasks::Data::Tree::Node] a node whose children all have the name of a plural form
  # @yieldparam path [::I18n::Tasks::KeyPath] its path in the tree
  # @yieldreturn [Boolean] whether to collapse it. Without a block, {#plural_forms?} decides. A tree with only some of
  #   the stored keys needs a block: `other` alone may be left of `{other: , title: }`.
  def collapse_plural_nodes!(tree)
    tree.leaves.map(&:parent).compact.uniq.each do |node|
      children = node.children
      next unless plural_form_names?(children)

      collapse = if block_given?
        yield(node, ::I18n::Tasks::KeyPath.new(node.walk_from_root.map(&:key)))
      else
        plural_forms?(children)
      end
      next unless collapse

      node.value = children.to_hash
      node.children = nil
      node.data.merge! children.first.data
    end
    tree
  end

  # @param [String] key i18n key
  # @param [String] locale to pull key data from
  # @return [String] the base form if the key is a specific plural form (e.g. apple for apple.many), the key otherwise.
  def depluralize_key(key, locale = base_locale)
    return key if key !~ PLURAL_KEY_RE

    key_name = last_key_part(key)
    parent_key = key[0..- (key_name.length + 2)]
    nodes = tree("#{locale}.#{parent_key}").presence || (locale != base_locale && tree("#{base_locale}.#{parent_key}"))
    if nodes && plural_group?(::I18n::Tasks::KeyPath.parse(parent_key), nodes)
      parent_key
    else
      key
    end
  end

  # @param [::I18n::Tasks::Data::Tree::Traversal] tree
  # @yieldparam node [::I18n::Tasks::Data::Tree::Node] plural node
  def plural_nodes(tree)
    return to_enum(:plural_nodes, tree) unless block_given?

    visited = Set.new
    tree.leaves do |node|
      parent = node.parent
      next if !parent || visited.include?(parent)

      yield parent if plural_forms?(parent.children)
      visited.add(parent)
    end
    self
  end

  # Whether the keys of these nodes can be a plural group. {#plural_group?} also looks at the base locale.
  # Explicit `0` and `1` forms alone are not: they need a form for the other counts, and are e.g. versions or ids.
  def plural_forms?(s)
    plural_form_names?(s) && s.any? { |node| PLURAL_KEY_SUFFIXES.include?(node.key) }
  end

  # Whether the keys under `path` are a plural group: all of them are plural forms, and the base locale, if it has any
  # keys there, has a plural group too. With `status: {other: , open: }` in the base locale, a translation that only has
  # `status.other` so far is not a plural group. With `{one: , other: , title: }`, which can be read with `count:`, a
  # translation without `title` is one: its `few` and `many` are not keys that the base locale lacks.
  # @param path [::I18n::Tasks::KeyPath] the path of the keys' parent, without the locale
  # @param children [Enumerable<::I18n::Tasks::Data::Tree::Node>, nil] the keys, in any locale
  # @param base [String] the base locale
  def plural_group?(path, children, base = base_locale)
    return false unless plural_form_names?(children)

    base_children = locale_tree_view(base).dig(*path)&.children.presence
    return plural_forms?(children) unless base_children

    plural_forms?(base_children) || plural_forms_with_other_keys?(base_children)
  end

  def plural_suffix?(key)
    PLURAL_KEY_SUFFIXES.include?(key) || EXPLICIT_0_1.include?(key)
  end

  # @param [String] locale
  # @return [Hash, nil] the rails-i18n plural configuration of the locale (`:keys` and `:rule`), nil if it has none.
  def rails_i18n_plural_config(locale)
    @rails_i18n_plural_configs ||= {}
    return @rails_i18n_plural_configs[locale] if @rails_i18n_plural_configs.key?(locale)

    @rails_i18n_plural_configs[locale] = begin
      configuration = load_rails_i18n_pluralization!(locale)
      configuration = configuration[locale.to_sym] || configuration[alternate_locale_from(locale).to_sym]
      configuration&.dig(:i18n, :plural)
    rescue SystemCallError, IOError
      nil
    end
  end

  # Loads rails-i18n pluralization config for the given locale.
  def load_rails_i18n_pluralization!(locale)
    path = File.join(Gem::Specification.find_by_name("rails-i18n").gem_dir, "rails", "pluralization", "#{locale}.rb")
    eval(File.read(path), binding, path) # rubocop:disable Security/Eval
  end

  # Counts from 0 up to this cover every plural rule in rails-i18n, as they look at `n % 100` at most.
  PLURAL_RULE_COUNTS = (0..1000)

  # @param [String] locale
  # @param [Array<String>] form_keys the plural forms of a group in the locale
  # @return [Hash{String => Integer}, nil] how many counts in PLURAL_RULE_COUNTS select each form,
  #   with the locale's rails-i18n rule, nil if the locale has no rule.
  def plural_form_counts(locale, form_keys)
    rule = rails_i18n_plural_config(locale)&.dig(:rule)
    return unless rule.respond_to?(:call)

    @plural_form_counts ||= {}
    @plural_form_counts[[locale, form_keys.sort]] ||=
      PLURAL_RULE_COUNTS.map { |count| plural_form_for_count(rule, form_keys, count) }.tally
  end

  # The plural forms that a group in the locale needs: those that the locale's rails-i18n rule selects for some whole
  # number. Not all the forms that rails-i18n lists: the Polish `other` is only used for decimals. An explicit `0` or
  # `1` form replaces a form that is only used for that count, such as the English `one`.
  # @param [String] locale
  # @param [Array<String>] form_keys the plural forms that the group has
  # @return [Array<Symbol>] empty if rails-i18n has no plural forms for the locale.
  def required_plural_forms(locale, form_keys = [])
    config = rails_i18n_plural_config(locale) || {}
    listed = config[:keys] || []
    return listed unless config[:rule].respond_to?(:call)

    # I18n looks these forms up for the counts 0 and 1 before it asks the rule
    explicit_counts = []
    explicit_counts << 0 if form_keys.include?("zero") || form_keys.include?("0")
    explicit_counts << 1 if form_keys.include?("1")
    @required_plural_forms ||= {}
    @required_plural_forms[[locale, explicit_counts]] ||=
      listed & (PLURAL_RULE_COUNTS.to_a - explicit_counts).map { |count| config[:rule].call(count) }
  end

  private

  def plural_form_names?(nodes)
    nodes.present? && nodes.all? { |node| node.leaf? && plural_suffix?(node.key) }
  end

  # Whether the nodes have `one` and a form for larger counts, next to any other keys.
  def plural_forms_with_other_keys?(nodes)
    keys = nodes.key_to_node
    keys.key?("one") && %w[few many other].any? { |form| keys.key?(form) }
  end

  # The form I18n::Backend::Pluralization picks for the count.
  def plural_form_for_count(rule, form_keys, count)
    return "zero" if count.zero? && form_keys.include?("zero")
    return count.to_s if count <= 1 && form_keys.include?(count.to_s)

    category = rule.call(count).to_s
    form_keys.include?(category) ? category : "other"
  end

  def alternate_locale_from(locale)
    re = /(\w{2})-*(\w{2,3})*/
    match = locale.match(re)
    language_code = match[1]
    country_code = match[2]
    "#{language_code}-#{country_code&.upcase}"
  end
end
