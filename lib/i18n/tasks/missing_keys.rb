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

    # How many references to follow for one key, as they may go in a circle (`a: :"a.b"`)
    MAX_REFERENCES = 20
    private_constant :MAX_REFERENCES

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
    def missing_used_locale_forest(locales, _base = base_locale)
      used = missing_used_key_tree
      locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
        forest.merge! locale => missing_used_keys(locale, used)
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
      locale_nodes = locale_tree_view(locale)
      external_nodes = data.external(locale)[locale.to_s]&.children
      # Copies only the selected nodes of the stored tree, so their data can be changed below
      locale_tree_view(compared_to).select_key_paths do |path, node|
        # a plural form is present if its group is
        path = plural_group_of(path, node) || path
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
        reference = used_reference(path, node)

        # An occurrence may carry candidate keys (for relative lookups). If any candidate key exists in the locale,
        # the usage is considered present. An occurrence is missing iff all its candidates are missing.
        occurrences.all? do |occ|
          if occ.respond_to?(:candidate_keys) && occ.candidate_keys.present?
            occ.candidate_keys.all? do |candidate|
              candidate = reference.call(candidate) if reference
              used_key_missing?(locale, KeyPath.parse(candidate), candidate, locale_nodes, external_nodes)
            end
          else
            # fallback to the scanned key, split on its dots again as I18n does: a used key's path may end in a blank
            # segment (`t(".title..")`), which I18n drops
            scanned_path ||= KeyPath.parse(path.to_s)
            used_key_missing?(locale, scanned_path, path.to_s, locale_nodes, external_nodes)
          end
        end
      end.then { |tree| move_below_reference_targets(tree, locale_nodes) }
        .tap { |tree| tree.leaves { |node| node.data[:type] = :missing_used } }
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
      read_path = follow_references(path, locale_nodes)
      !stored_value?(locale_nodes.dig(*read_path)) && !external_nodes&.dig(*read_path) &&
        !ignore_key?(key, :missing, locale) &&
        (read_path == path || !ignore_key?(read_path.to_s, :missing, locale))
    end
    private :used_key_missing?

    # A key below a reference in the locale (`alias.title`, with `alias: :section`) is the key that I18n reads
    # (`section.title`). Adding `alias.title` would replace the reference.
    # @param path [KeyPath]
    # @param nodes [Data::Tree::Siblings] the locale's keys
    # @return [KeyPath] `path` if none of its ancestors is a reference, or if the references go in a circle
    def follow_references(path, nodes)
      followed = path
      MAX_REFERENCES.times do
        count = reference_ancestor_size(followed, nodes)
        return followed unless count

        target = KeyPath.parse(nodes.dig(*followed.segments.first(count)).value)
        followed = followed.drop(count).segments.inject(target) { |parent, segment| parent.child(segment) }
      end
      path
    end
    private :follow_references

    # @param tree [Data::Tree::Siblings] missing keys
    # @return [Data::Tree::Siblings] `tree`, with the keys below a reference in the locale under the reference's target
    def move_below_reference_targets(tree, locale_nodes)
      moved = tree.key_paths.filter_map do |path, node|
        target = follow_references(path, locale_nodes)
        [node, path, target] unless target == path
      end
      return tree if moved.empty?

      tree = tree.remove_nodes_and_emptied_ancestors(Set.new(moved.map(&:first)))
      moved.each do |node, path, target|
        copy = node.derive(key: target.last)
        move_ref_info!(copy.data, path.to_s, target.to_s) if copy.data[:ref_info]
        tree.merge!(key_tree_at(target, copy), warn: false)
      end
      tree
    end
    private :move_below_reference_targets

    # The report shows a resolved key as the reference and its target (`link.text ⮕ section`): when the key moves from
    # `mid.text` to `section.text`, so does the target.
    def move_ref_info!(data, from_key, to_key)
      ref_key, target = data[:ref_info]
      rest = from_key.delete_prefix(target)
      if to_key.end_with?(rest)
        data[:ref_info] = [ref_key, to_key.delete_suffix(rest)]
      else
        # a reference below the target: there is no single target to show
        data.delete(:ref_info)
      end
    end
    private :move_ref_info!

    # @return [Integer, nil] the number of segments of the ancestor of `path` that is a reference
    def reference_ancestor_size(path, nodes)
      path.segments.each_with_index do |segment, i|
        node = nodes&.key_to_node&.[](segment)
        return nil unless node
        return ((i + 1 < path.size) ? i + 1 : nil) if node.reference?

        nodes = node.children
      end
      nil
    end
    private :reference_ancestor_size

    # The candidate keys of a usage are the keys in the source. When one goes through a reference in the locale data
    # (`link: :target`), the usage is reported under two other keys: the reference key itself (`link`, also for
    # `t("link.title")`), and what it resolves to (`target`, or `target.title`).
    # @return [Proc, nil] gives the key to look up for a candidate key, nil if `node` is not from a reference
    def used_reference(path, node)
      case node.data[:ref_type]
      when :reference_usage_key
        ref_key = path.to_s
        ->(key) { key.start_with?("#{ref_key}.") ? ref_key : key }
      when :reference_usage_resolved
        ref_key, target = node.data[:ref_info]
        ->(key) { (key == ref_key || key.start_with?("#{ref_key}.")) ? "#{target}#{key.delete_prefix(ref_key)}" : key }
      end
    end
    private :used_reference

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

    # @return [PluralUsage, nil] the plural groups that the source never uses with `count:`, or nil when none can be
    #   skipped: without Prism, with `search.plural_usage: false`, or when the base locale has all plural forms.
    def plural_usage(base)
      return unless search_config.fetch(:plural_usage, true) && prism_scanner_active?

      candidates = incomplete_plural_groups(base)
      return if candidates.empty?

      PluralUsage.new(
        candidates:,
        used: missing_used_key_tree,
        hints: plural_hint_occurrences,
        replace_key_exp: method(:replace_key_exp),
        log: ->(message) { log_verbose message }
      )
    end

    # @return [Data::Tree::Siblings] the used key tree, kept while {#missing_locale_forest} runs, as it only reads it
    def missing_used_key_tree
      return used_key_tree unless @reuse_missing_used_key_tree

      @missing_used_key_tree ||= used_key_tree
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
