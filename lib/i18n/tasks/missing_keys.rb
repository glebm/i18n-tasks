# frozen_string_literal: true

require "set"
module I18n::Tasks
  module MissingKeys # rubocop:disable Metrics/ModuleLength
    MISSING_TYPES = %w[
      used
      diff
      plural
    ].freeze

    def self.missing_keys_types
      @missing_keys_types ||= MISSING_TYPES
    end

    def missing_keys_types
      MissingKeys.missing_keys_types
    end

    # @param types [:used, :diff, :plural] all if `nil`.
    # @return [Siblings] a forest whose roots are the locales.
    #   Adapter for {#missing_locale_forest}, which new code should use.
    def missing_keys(locales: nil, types: nil, base_locale: nil)
      missing_locale_forest(locales: locales, types: types, base_locale: base_locale).to_siblings
    end

    # @param types [:used, :diff, :plural] all if `nil`.
    # @return [Data::LocaleForest]
    def missing_locale_forest(locales: nil, types: nil, base_locale: nil)
      locales ||= self.locales
      types ||= missing_keys_types
      base = base_locale || self.base_locale
      types.each_with_object(Data::LocaleForest.new) do |type, forest|
        # A key missing as used (`q`) and keys under it missing from the base locale (`q.r`) are both reported: no
        # warning that the leaf `q` gets children, as it is not in the data
        forest.merge_quietly! send(:"missing_#{type}_locale_forest", locales, base)
      end
    end

    # @return [Siblings] a forest whose roots are the locales.
    #   Adapter for {#eq_base_locale_forest}, which new code should use.
    def eq_base_keys(opts = {})
      eq_base_locale_forest(locales: opts[:locales]).to_siblings
    end

    # @return [Data::LocaleForest] per locale, the keys whose value is the same as in the base locale.
    def eq_base_locale_forest(locales: nil, base_locale: nil)
      base = base_locale || self.base_locale
      locales = Array(locales).presence || self.locales
      base_tree = locale_tree_view(base)
      (locales - [base]).each_with_object(Data::LocaleForest.new) do |locale, forest|
        forest.merge! locale => equal_values_keys(locale, base_tree)
      end
    end

    # @deprecated Use {#missing_diff_locale_forest}, and `to_siblings` on it for a forest whose roots are the locales.
    # @return [Siblings] Adapter for {#missing_diff_locale_forest}.
    def missing_diff_forest(locales, base = base_locale)
      warn_deprecated_method "missing_diff_forest", "missing_diff_locale_forest(locales, base).to_siblings"
      missing_diff_locale_forest(locales, base).to_siblings
    end

    # @deprecated Use {#missing_used_locale_forest}, and `to_siblings` on it for a forest whose roots are the locales.
    # @return [Siblings] Adapter for {#missing_used_locale_forest}.
    def missing_used_forest(locales, base = base_locale)
      warn_deprecated_method "missing_used_forest", "missing_used_locale_forest(locales).to_siblings"
      missing_used_locale_forest(locales, base).to_siblings
    end

    # @deprecated Use {#missing_plural_locale_forest}, and `to_siblings` on it for a forest whose roots are the locales.
    # @return [Siblings] Adapter for {#missing_plural_locale_forest}.
    def missing_plural_forest(locales, base = base_locale)
      warn_deprecated_method "missing_plural_forest", "missing_plural_locale_forest(locales).to_siblings"
      missing_plural_locale_forest(locales, base).to_siblings
    end

    # @return [Data::LocaleForest]
    def missing_diff_locale_forest(locales, base = base_locale)
      forest = Data::LocaleForest.new
      # present in base but not locale
      (locales - [base]).each do |locale|
        forest.merge! locale => missing_diff_keys(locale, base)
      end
      if locales.include?(base)
        # present in locale but not base
        (self.locales - [base]).each do |locale|
          forest.merge! base => missing_diff_keys(base, locale)
        end
      end
      forest
    end

    # @return [Data::LocaleForest]
    def missing_used_locale_forest(locales, _base = base_locale)
      used = used_key_tree
      locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
        forest.merge! locale => missing_used_keys(locale, used)
      end
    end

    # @return [Data::LocaleForest]
    def missing_plural_locale_forest(locales, _base = base_locale)
      locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
        required_keys = required_plural_keys_for_locale(locale)
        next if required_keys.empty?

        tree = empty_forest
        # Reads the stored tree, not a copy, and copies only the reported groups
        each_stored_plural_group(locale_tree_view(locale)) do |key, node|
          children = node.children
          present_keys = Set.new(children.map { |c| c.key.to_sym })
          next if ignore_key?(key, :missing)
          next if present_keys.superset?(required_keys)

          # `derive` copies the data, so the stored node's data is not created or changed. Merged at the node's own
          # path: `tree[key] =` would split a blank or dotted segment of `key` on its dots.
          copy = node.derive(value: children.to_hash, children: nil).tap do |c|
            c.data.update(type: :missing_plural, missing_keys: (required_keys - present_keys).to_a)
          end
          tree.merge! key_tree_at_path_of(node, copy)
        end
        forest.merge! locale => tree
      end
    end

    def required_plural_keys_for_locale(locale)
      @plural_keys_for_locale ||= {}
      return @plural_keys_for_locale[locale] if @plural_keys_for_locale.key?(locale)

      @plural_keys_for_locale[locale] = Set.new(rails_i18n_plural_config(locale)&.dig(:keys) || [])
    end

    # keys present in compared_to, but not in locale
    # @deprecated Use `Data::LocaleForest.new(locale => missing_diff_keys(locale, compared_to)).to_siblings`.
    #   {#missing_diff_keys} alone is the key tree without the locale root: its keys need `root: true`.
    # @return [Siblings] a forest with a `locale` root. Adapter for {#missing_diff_keys}.
    def missing_diff_tree(locale, compared_to = base_locale)
      warn_deprecated_method "missing_diff_tree",
        "Data::LocaleForest.new(locale => missing_diff_keys(locale, compared_to)).to_siblings"
      Data::LocaleForest.new(locale => missing_diff_keys(locale, compared_to)).to_siblings
    end

    # keys present in compared_to, but not in locale
    # @return [Siblings] a key tree (no locale root), its nodes' data pointing at `locale`.
    def missing_diff_keys(locale, compared_to = base_locale)
      locale_nodes = locale_tree_view(locale)
      external_nodes = data.external(locale)[locale.to_s]&.children
      # Copies only the selected nodes of the stored tree, so their data can be changed below
      select_stored_keys(locale_tree_view(compared_to)) do |key, node, parts|
        # a plural form is present if its group is: the group is the node's parent, not looked up by key.
        # Explicit `0` and `1` forms are not depluralized, as with {#depluralize_key}: they are reported themselves.
        if parts.size > 1 && PluralKeys::PLURAL_KEY_SUFFIXES.include?(node.key) && plural_forms?(node.parent.children)
          key = key[0...-(node.key.length + 1)]
          parts = parts[0...-1]
        end
        !stored_value?(locale_nodes.dig(*parts)) && !external_nodes&.dig(*parts) &&
          !ignore_key?(key, :missing, locale)
      end.tap do |tree|
        tree.leaves do |node|
          # change path and locale to base
          data = {type: :missing_diff, locale: locale, missing_diff_locale: node.data[:locale]}
          if node.data.key?(:path)
            data[:path] = LocalePathname.replace_locale(node.data[:path], node.data[:locale], locale)
          end
          node.data.update data
        end
      end
    end

    # keys used in the code missing translations in locale
    # @param used [Siblings] the forest from {#used_tree}, with the `used` root.
    # @deprecated Use `Data::LocaleForest.new(locale => missing_used_keys(locale, used_keys)).to_siblings`, where
    #   `used_keys` is a key tree such as {#used_key_tree}, not a forest with the `used` root as `used:` is here.
    #   {#missing_used_keys} alone is the key tree without the locale root: its keys need `root: true`.
    # @return [Siblings] a forest with a `locale` root. Adapter for {#missing_used_keys}.
    def missing_used_tree(locale, used: nil)
      warn_deprecated_method "missing_used_tree",
        "Data::LocaleForest.new(locale => missing_used_keys(locale, used_keys)).to_siblings",
        "`used_keys` is a key tree: for the `used:` forest, `Data::LocaleForest.detach(used.get(\"used\").children)`."
      used = used ? Data::LocaleForest.detach(used.get("used")&.children) : used_key_tree
      Data::LocaleForest.new(locale => missing_used_keys(locale, used)).to_siblings
    end

    # keys used in the code missing translations in locale
    # @param used [Siblings] the key tree from {#used_key_tree}.
    # @return [Siblings] a key tree
    def missing_used_keys(locale, used = used_key_tree)
      used.select_keys(root: true) do |key, node|
        occurrences = node.data[:occurrences] || []

        # An occurrence may carry candidate keys (for relative lookups). If any
        # candidate key exists in the locale, the usage is considered present.
        occurrences_all_missing = occurrences.all? do |occ|
          candidates = if occ.respond_to?(:candidate_keys) && occ.candidate_keys.present?
            occ.candidate_keys
          else
            # fallback to the scanned key
            [key]
          end

          # Occurrence is missing iff all its candidates are missing
          candidates.all? { |c| locale_key_missing?(locale, c) }
        end

        occurrences_all_missing
      end.tap { |tree| tree.leaves { |node| node.data[:type] = :missing_used } }
    end

    # @return [Siblings] the keys used in the source (strict), as a key tree.
    def used_key_tree
      Data::LocaleForest.detach(used_tree(strict: true).get("used")&.children)
    end

    # @deprecated Use `Data::LocaleForest.new(locale => equal_values_keys(locale, locale_tree_view(compare_to)))
    #   .to_siblings`. {#equal_values_keys} alone is the key tree without the locale root: its keys need `root: true`.
    # @return [Siblings] a forest with a `locale` root. Adapter for {#equal_values_keys}.
    def equal_values_tree(locale, compare_to = base_locale)
      warn_deprecated_method "equal_values_tree",
        "Data::LocaleForest.new(locale => equal_values_keys(locale, locale_tree_view(compare_to))).to_siblings"
      Data::LocaleForest.new(locale => equal_values_keys(locale, locale_tree_view(compare_to))).to_siblings
    end

    # @param base_tree [Siblings] the tree to compare with, e.g. `locale_tree_view(base_locale)`.
    # @return [Siblings] a key tree of the keys of `locale` whose value is the same as in `base_tree`.
    def equal_values_keys(locale, base_tree)
      matches = Set.new.compare_by_identity
      collect_equal_values(locale, base_tree, locale_tree_view(locale), matches)
      locale_tree_view(locale).select_nodes { |node| matches.include?(node) }
        .tap { |tree| tree.leaves { |node| node.data[:type] = :eq_base } }
    end

    # Walks the base tree and the locale's tree side by side, child by child, so that a key with a blank segment
    # (`nested.`) or a dot in a segment (`"a.b"`) is compared with itself, not with its parent or a nested key.
    # Adds the nodes of `nodes` whose value is the same as in the base and their ancestors to `matches`.
    def collect_equal_values(locale, base_nodes, nodes, matches)
      nodes.each do |node|
        base_node = base_nodes.key_to_node[node.key]
        next unless base_node

        if node.children?
          collect_equal_values(locale, base_node.children, node.children, matches) if base_node.children?
        # an empty mapping (`section: {}`) has no children but is not a value
        elsif node.leaf? && !node.reference? && node.value == base_node.value &&
            !ignore_key?(node.full_key(root: false), :eq_base, locale)
          node.walk_to_root { |ancestor| matches << ancestor }
        end
      end
    end

    # Like `select_keys(root: false)` on a tree from {#locale_tree_view}, but builds each key while walking down
    # instead of with `Node#full_key`, which would keep the key of every stored node in memory.
    # @yieldparam key [String] the full key, without the locale
    # @yieldparam node [Node] the leaf
    # @yieldparam parts [Array<String>] the keys of the leaf and its ancestors, without the locale. Blank or dotted
    #   segments are kept as they are, so `Siblings#dig(*parts)` finds the same key in another tree.
    #   The array is reused for the next leaf: copy it to keep it.
    # @return [Siblings] a key tree with copies of the selected leaves and their ancestors
    def select_stored_keys(tree, &)
      matches = Set.new.compare_by_identity
      collect_stored_keys(tree, nil, [], matches, &)
      tree.select_nodes { |node| matches.include?(node) }
    end

    def collect_stored_keys(nodes, prefix, parts, matches, &block)
      nodes.each do |node|
        key = prefix ? "#{prefix}.#{node.key}" : node.key
        parts.push(node.key)
        if node.children
          collect_stored_keys(node.children, key, parts, matches, &block)
        elsif block.call(key, node, parts)
          node.walk_to_root { |ancestor| break unless matches.add?(ancestor) }
        end
        parts.pop
      end
    end

    # Like {#plural_nodes}, for a tree from {#locale_tree_view}: yields each group of plural forms with its full key,
    # built while walking down instead of with `Node#full_key`, which would keep it on the stored node.
    # @yieldparam key [String] the full key, without the locale
    # @yieldparam node [Data::Tree::Node] the stored node of the group
    def each_stored_plural_group(nodes, prefix = nil, &)
      nodes.each do |node|
        next unless node.children?

        key = prefix ? "#{prefix}.#{node.key}" : node.key
        if plural_forms?(node.children)
          yield key, node
        else
          each_stored_plural_group(node.children, key, &)
        end
      end
    end

    # Like {#key_value?}, for a node already found: whether it has a value or children.
    def stored_value?(node)
      !node.nil? && (!node.children.nil? || !node.value.nil?)
    end

    # @param node [Node] a node of a tree from {#locale_tree_view}
    # @param copy [Node] the node to put at the path of `node`
    # @return [Siblings] a key tree (no locale root) with `copy` at the path of `node`
    def key_tree_at_path_of(node, copy)
      ancestor = node.parent
      while ancestor.parent?
        copy = Data::Tree::Node.new(key: ancestor.key, children: [copy])
        ancestor = ancestor.parent
      end
      Data::Tree::Siblings.new(nodes: [copy])
    end

    def locale_key_missing?(locale, key)
      !key_value?(key, locale) && !external_key?(key, locale) && !ignore_key?(key, :missing, locale)
    end

    # No longer used by i18n-tasks: reports group keys with {Reports::Base#missing_rows} instead.
    # @param [::I18n::Tasks::Data::Tree::Siblings] forest
    # @yield [::I18n::Tasks::Data::Tree::Node]
    # @yieldreturn [Boolean] whether to collapse the node
    def collapse_same_key_in_locales!(forest)
      locales_and_node_by_key = {}
      to_remove = []
      forest.each do |root|
        locale = root.key
        root.keys do |key, node|
          next unless yield node

          if locales_and_node_by_key.key?(key)
            locales_and_node_by_key[key][0] << locale
          else
            locales_and_node_by_key[key] = [[locale], node]
          end
          to_remove << node
        end
      end
      forest.remove_nodes_and_emptied_ancestors! to_remove
      locales_and_node_by_key.each_with_object({}) do |(key, (locales, node)), inv|
        (inv[locales.sort.join("+")] ||= []) << [key, node]
      end.map do |locales, keys_nodes|
        keys_nodes.each do |(key, node)|
          forest["#{locales}.#{key}"] = node
        end
      end
      forest
    end
  end
end
