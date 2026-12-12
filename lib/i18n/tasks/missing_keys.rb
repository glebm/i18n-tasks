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
    # @deprecated Use {#missing_locale_forest}, and `to_siblings` on it for a forest whose roots are the locales.
    # @return [Siblings] a forest whose roots are the locales. Adapter for {#missing_locale_forest}. Specs that apps
    #   copied from the templates before they used {#missing_locale_forest} call it.
    def missing_keys(locales: nil, types: nil, base_locale: nil)
      warn_deprecated_method "missing_keys", "missing_locale_forest (same keyword arguments)",
        I18n::Tasks::Logging::SIBLINGS_ADAPTER_NOTE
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

    # @deprecated Use {#eq_base_locale_forest}, and `to_siblings` on it for a forest whose roots are the locales.
    # @return [Siblings] a forest whose roots are the locales. Adapter for {#eq_base_locale_forest}.
    def eq_base_keys(opts = {})
      warn_deprecated_method "eq_base_keys", "eq_base_locale_forest (with the same locales: keyword argument)",
        I18n::Tasks::Logging::SIBLINGS_ADAPTER_NOTE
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
        each_stored_plural_group(locale_tree_view(locale)) do |path, node|
          full_key = path.to_s
          children = node.children
          present_keys = Set.new(children.map { |c| c.key.to_sym })
          next if ignore_key?(full_key, :missing)
          next if present_keys.superset?(required_keys)
          next if prism_scanner_active? && key_used_only_without_count?(full_key)

          # `derive` copies the data, so the stored node's data is not created or changed
          copy = node.derive(value: children.to_hash, children: nil).tap do |c|
            c.data.update(type: :missing_plural, missing_keys: (required_keys - present_keys).to_a)
          end
          tree.merge! key_tree_at(path, copy)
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
      locale_tree_view(compared_to).select_key_paths do |path, node|
        # a plural form is present if its group is: the group is the node's parent, not looked up by key.
        # Explicit `0` and `1` forms are not depluralized, as with {#depluralize_key}: they are reported themselves.
        if path.size > 1 && PluralKeys::PLURAL_KEY_SUFFIXES.include?(node.key) && plural_forms?(node.parent.children)
          path = path.parent
        end
        !stored_value?(locale_nodes.dig(*path)) && !external_nodes&.dig(*path) &&
          !ignore_key?(path.to_s, :missing, locale)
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
      locale_nodes = locale_tree_view(locale)
      external_nodes = data.external(locale)[locale.to_s]&.children
      used.select_key_paths do |path, node|
        occurrences = node.data[:occurrences] || []
        scanned_path = nil

        # An occurrence may carry candidate keys (for relative lookups). If any candidate key exists in the locale,
        # the usage is considered present. An occurrence is missing iff all its candidates are missing.
        occurrences.all? do |occ|
          if occ.respond_to?(:candidate_keys) && occ.candidate_keys.present?
            occ.candidate_keys.all? do |candidate|
              used_key_missing?(locale, KeyPath.parse(candidate), candidate, locale_nodes, external_nodes)
            end
          else
            # fallback to the scanned key, split on its dots again as I18n does: a used key's path may end in a blank
            # segment (`t(".title..")`), which I18n drops
            scanned_path ||= KeyPath.parse(path.to_s)
            used_key_missing?(locale, scanned_path, path.to_s, locale_nodes, external_nodes)
          end
        end
      end.tap { |tree| tree.leaves { |node| node.data[:type] = :missing_used } }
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
      collect_equal_values(locale, base_tree, locale_tree_view(locale), KeyPath::EMPTY, matches)
      locale_tree_view(locale).select_nodes { |node| matches.include?(node) }
        .tap { |tree| tree.leaves { |node| node.data[:type] = :eq_base } }
    end

    # Walks the base tree and the locale's tree side by side, child by child, so that a key with a blank segment
    # (`nested.`) or a dot in a segment (`"a.b"`) is compared with itself, not with its parent or a nested key.
    # Adds the nodes of `nodes` whose value is the same as in the base and their ancestors to `matches`.
    # @param path [KeyPath] the path of the parent of `nodes`, built while walking down.
    def collect_equal_values(locale, base_nodes, nodes, path, matches)
      nodes.each do |node|
        base_node = base_nodes.key_to_node[node.key]
        next unless base_node

        if node.children?
          if base_node.children?
            collect_equal_values(locale, base_node.children, node.children, path.child(node.key), matches)
          end
        # an empty mapping (`section: {}`) has no children but is not a value
        elsif node.leaf? && !node.reference? && node.value == base_node.value &&
            !ignore_key?(path.child(node.key).to_s, :eq_base, locale)
          node.walk_to_root { |ancestor| matches << ancestor }
        end
      end
    end

    # Like {#plural_nodes}, for a tree from {#locale_tree_view}: yields each group of plural forms with its path,
    # built while walking down.
    # @yieldparam path [KeyPath] the path of the group, without the locale
    # @yieldparam node [Data::Tree::Node] the stored node of the group
    def each_stored_plural_group(nodes, prefix = KeyPath::EMPTY, &)
      nodes.each do |node|
        next unless node.children?

        path = prefix.child(node.key)
        if plural_forms?(node.children)
          yield path, node
        else
          each_stored_plural_group(node.children, path, &)
        end
      end
    end

    # Like {#key_value?}, for a node already found: whether it has a value or children.
    def stored_value?(node)
      !node.nil? && (!node.children.nil? || !node.value.nil?)
    end

    # @param path [KeyPath] the path of `node`, without the locale
    # @return [Siblings] a key tree (no locale root) with `node` at `path`. Unlike `tree[path.to_s] = node`, keeps a
    #   blank or dotted segment as it is.
    def key_tree_at(path, node)
      path.parent.segments.reverse_each { |segment| node = Data::Tree::Node.new(key: segment, children: [node]) }
      Data::Tree::Siblings.new(nodes: [node])
    end

    # @deprecated No longer used by i18n-tasks: `missing` looks the used keys up by path in the stored locale trees,
    #   without calling {#key_value?} or {#external_key?}, so overriding these no longer changes what it reports.
    def locale_key_missing?(locale, key)
      warn_deprecated_method "locale_key_missing?",
        "`!key_value?(key, locale) && !external_key?(key, locale) && !ignore_key?(key, :missing, locale)`",
        "`missing` no longer calls it, nor `key_value?` or `external_key?`."
      !key_value?(key, locale) && !external_key?(key, locale) && !ignore_key?(key, :missing, locale)
    end

    # Like {#locale_key_missing?}, looking the key up by path in the locale's stored tree and its external tree,
    # without reading the locale's forest again or building the hash of a subtree.
    # @param path [KeyPath] the key, as {KeyPath.parse} splits it: the same segments as `key_value?` looks up
    # @param key [String] the key as written, for the ignore patterns
    def used_key_missing?(locale, path, key, locale_nodes, external_nodes)
      !stored_value?(locale_nodes.dig(*path)) && !external_nodes&.dig(*path) &&
        !ignore_key?(key, :missing, locale)
    end
    private :used_key_missing?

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

    private

    # @return [Hash{String => Set<Results::Occurrence>}] every key the source may use, including candidate keys.
    def source_key_occurrences_map
      @source_key_occurrences_map ||= {}.tap do |map|
        # used_tree replaces the occurrences of keys it resolves references for, so read both trees.
        [used_in_source_tree(strict: false), used_tree(strict: false)].each do |tree|
          tree.nodes do |node|
            occurrences = node.data[:occurrences]
            next if occurrences.blank?

            occurrences.each do |occurrence|
              [node.full_key(root: false), *occurrence.candidate_keys].compact.each do |key|
                (map[key] ||= Set.new) << occurrence
              end
            end
          end
        end
      end
    end

    # A key is skipped only when it is used, every use is known to omit `count:` (`plural: false`),
    # and no dynamic key that may be used with `count:` could be this key.
    def key_used_only_without_count?(key)
      (@key_used_only_without_count ||= {}).fetch(key) do
        occurrences = source_key_occurrences_map.fetch(key, []).to_a +
          dynamic_source_key_patterns.flat_map { |pattern, occs| pattern.match?(key) ? occs.to_a : [] }
        @key_used_only_without_count[key] = occurrences.any? &&
          occurrences.all? { |occ| occ.plural == false } &&
          dynamic_plural_key_patterns.none? { |pattern| pattern.match?(key) }
      end
    end

    # Dynamic keys that may be used with `count:`, such as `t("items.#{type}", count: n)` or `t(key, count: n)`.
    # Unlike for `unused`, each `#{...}` matches any number of key segments, and a key with no static text
    # matches every key, so that such a call never hides missing plural forms.
    def dynamic_plural_key_patterns
      @dynamic_plural_key_patterns ||= source_key_occurrences_map.filter_map do |source_key, occurrences|
        next unless source_key.include?('#{') || source_key.end_with?(".")
        next if occurrences.all? { |occ| occ.plural == false }

        placeholder = "\u0000"
        pattern = Regexp.escape(replace_key_exp(source_key, placeholder)).gsub(placeholder, ".*")
        pattern += ".*" if source_key.end_with?(".")
        /\A#{pattern}\z/
      end
    end

    # Dynamic keys such as `"items.#{type}"`, with their occurrences, matched the same way as for `unused`.
    def dynamic_source_key_patterns
      @dynamic_source_key_patterns ||= expr_key_patterns.filter_map do |source_key, pattern|
        occurrences = source_key_occurrences_map[source_key]
        [compile_key_pattern(pattern), occurrences] if occurrences
      end
    end

    def prism_scanner_active?
      return @prism_scanner_active if defined?(@prism_scanner_active)

      @prism_scanner_active = search_config[:prism].present? ||
        search_config[:scanners].any? { |(_class_name, args)| args&.dig(:prism).present? }
    end
  end
end
