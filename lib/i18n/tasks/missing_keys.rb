# frozen_string_literal: true

require "set"
require "i18n/tasks/plural_usage"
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
      # The used and plural types read the same used key tree: build it once for this call
      @missing_used_key_tree = nil
      @reuse_missing_used_key_tree = true
      types.each_with_object(Data::LocaleForest.new) do |type, forest|
        # A key missing as used (`q`) and keys under it missing from the base locale (`q.r`) are both reported: no
        # warning that the leaf `q` gets children, as it is not in the data
        forest.merge_quietly! send(:"missing_#{type}_locale_forest", locales, base)
      end
    ensure
      @missing_used_key_tree = nil
      @reuse_missing_used_key_tree = false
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
    def missing_used_locale_forest(locales, base = base_locale)
      used = missing_used_key_tree
      calls = used_key_calls(used)
      base_lookup = key_lookup(base)
      locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
        lookup = (locale == base) ? base_lookup : key_lookup(locale)
        forest.merge! locale => missing_used_keys(locale, used, calls: calls, lookup: lookup, base_lookup: base_lookup)
      end
    end

    # @return [Data::LocaleForest]
    def missing_plural_locale_forest(locales, base = base_locale)
      usage = plural_usage(base)
      locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
        required_keys = required_plural_keys_for_locale(locale)
        next if required_keys.empty?

        tree = empty_forest
        # Reads the stored tree, not a copy, and copies only the reported groups
        each_plural_group(locale_tree_view(locale)) do |path, node|
          full_key = path.to_s
          children = node.children
          next if ignore_key?(full_key, :missing, locale)

          missing_forms = (required_keys - children.map { |c| c.key.to_sym })
            .reject { |form| ignore_key?(path.child(form).to_s, :missing, locale) }
          next if missing_forms.empty?
          next if usage&.skip?(full_key)

          # `derive` copies the data, so the stored node's data is not created or changed
          copy = node.derive(value: children.to_hash, children: nil).tap do |c|
            c.data.update(type: :missing_plural, missing_keys: missing_forms.to_a)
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
      lookup = key_lookup(locale)
      # Copies only the selected nodes of the stored tree, so their data can be changed below
      locale_tree_view(compared_to).select_key_paths do |path, node|
        # a plural form is present if its group is
        path = plural_group_of(path, node) || path
        # A key below a reference in this locale (`link.title`, with `link: :section`) would replace the reference
        !lookup.key?(path) && !lookup.below_reference?(path) && !ignore_key?(path.to_s, :missing, locale)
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
      used = used ? Data::LocaleForest.detach(used.get("used")&.children) : used_key_tree(references: false)
      Data::LocaleForest.new(locale => missing_used_keys(locale, used)).to_siblings
    end

    # keys used in the code missing translations in locale
    #
    # A call is reported under the keys to add for it, the first of these that there are:
    # - the keys that the base locale reads, references included, as {#missing_diff_keys} does: translating a more
    #   specific key would hide a later translation of those
    # - the key that a reference of the locale leads to (`target`, with `link: :target`)
    # - the key in the source
    # @param used [Siblings] the key tree from {#used_key_tree}, with `references: false`: the keys in the source.
    # @return [Siblings] a key tree
    def missing_used_keys(locale, used = used_key_tree(references: false), calls: used_key_calls(used),
      lookup: key_lookup(locale), base_lookup: key_lookup(base_locale))
      kept = {}.compare_by_identity
      moved = {}
      calls.each do |path, node, occurrence, candidates|
        result = lookup.resolve(candidates)
        next if result.found || missing_ignored?(locale, candidates, result)

        missing_keys_to_add(path, candidates, result, lookup, base_lookup).each do |key|
          next if ignore_key?(key.to_s, :missing, locale)
          next (kept[node] ||= []) << occurrence if key == path

          data = (moved[key] ||= {occurrences: []})
          data[:occurrences] |= [occurrence]
          data.merge!(ref_type: :reference_usage_resolved, ref_info: result.ref_info) if key == result.target
        end
      end
      missing_calls_tree(used, kept, moved)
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

    # @return [Array<Array(KeyPath, Node, Occurrence, Array<KeyPath>)>] the calls in the source: the path and the node
    #   that each is under in the used key tree, and the keys it may read. Parsed once for all the locales.
    def used_key_calls(used)
      used.key_paths.flat_map do |path, node|
        (node.data[:occurrences] || []).map { |occurrence| [path, node, occurrence, KeyLookup.candidates(occurrence, path)] }
      end
    end

    # @param result [KeyLookup::Result]
    # @return [Boolean] whether a call without a translation is not reported: one of the keys in the source is
    #   ignored, or the references in the locale lead to no key that could be added
    def missing_ignored?(locale, candidates, result)
      if result.broken
        warn_broken_reference(locale, result.steps.first)
        return true
      end
      candidates.any? { |key| ignore_key?(key.to_s, :missing, locale) }
    end

    # @return [Array<KeyPath>] the keys that the locale needs for a call without a translation
    def missing_keys_to_add(path, candidates, result, lookup, base_lookup)
      unless lookup.equal?(base_lookup)
        # References that go in a circle are read more than once
        steps = base_lookup.resolve(result.target ? [result.target] : candidates).steps.uniq
        # `link` and `target`, when the base locale has `link: :target` and this locale has neither
        return steps.reject { |key| lookup.key?(key) || lookup.below_reference?(key) } if steps.any? && !lookup.key?(steps.first)
      end
      [result.target || path]
    end

    # @param kept [Hash{Node => Array<Occurrence>}] the nodes of `used` to report, with the calls that lack a translation
    # @param moved [Hash{KeyPath => Hash}] the data of the keys to report in place of those in the source
    # @return [Siblings] a key tree
    def missing_calls_tree(used, kept, moved)
      nodes = Set.new.compare_by_identity
      kept.each_key { |node| Data::Tree::Traversal.add_with_ancestors(nodes, node) }
      tree = used.select_nodes { |node| nodes.include?(node) }
      kept.each do |node, occurrences|
        next if occurrences.size == node.data[:occurrences].size

        tree.dig(*node_path(node)).data[:occurrences] = occurrences
      end
      moved.each do |path, data|
        present = tree.dig(*path)
        data[:occurrences] = (present.data[:occurrences] || []) | data[:occurrences] if present
        tree.merge!(key_tree_at(path, Data::Tree::Node.new(key: path.last, data: data)), warn: false)
      end
      tree.tap { tree.leaves { |node| node.data[:type] = :missing_used } }
    end

    def node_path(node)
      node.walk_to_root.map(&:key).reverse
    end

    def warn_broken_reference(locale, reference)
      return unless (@broken_references ||= Set.new).add?([locale, reference])

      log_warn "The reference #{reference.to_s.inspect} in #{locale.inspect} leads to no key: it is empty or circular"
    end

    # @return [PluralUsage, nil] the plural groups that the source never uses with `count:`, or nil when none can be
    #   skipped: without Prism, with `search.plural_usage: false`, or when the base locale has all plural forms.
    def plural_usage(base)
      return unless search_config.fetch(:plural_usage, true) && prism_scanner_active?

      candidates = incomplete_plural_groups(base)
      return if candidates.empty?

      PluralUsage.new(
        candidates:,
        used: missing_used_key_tree,
        lookups: locales.map { |locale| key_lookup(locale) },
        hints: plural_hint_occurrences,
        replace_key_exp: method(:replace_key_exp),
        log: ->(message) { log_verbose message }
      )
    end

    # @return [Data::Tree::Siblings] the used key tree, kept while {#missing_locale_forest} runs, as it only reads it
    def missing_used_key_tree
      return used_key_tree(references: false) unless @reuse_missing_used_key_tree

      @missing_used_key_tree ||= used_key_tree(references: false)
    end

    # @return [Set<String>] the plural groups of the locale that lack some of its plural forms
    def incomplete_plural_groups(locale)
      required_keys = required_plural_keys_for_locale(locale)
      groups = Set.new
      return groups if required_keys.empty?

      each_plural_group(locale_tree_view(locale)) do |path, node|
        groups << path.to_s unless Set.new(node.children.map { |c| c.key.to_sym }).superset?(required_keys)
      end
      groups
    end

    def prism_scanner_active?
      configs = search_config[:scanners].map { |(_class_name, args)| args }
      [search_config, *configs].any? { |conf| conf && Scanners::RubyScanner.mode(conf) }
    end
  end
end
