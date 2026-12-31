# frozen_string_literal: true

require "set"

module I18n
  module Tasks
    module UnusedKeys
      # @param [Boolean, nil] strict if true, do not match dynamic keys. Defaults to `search.strict`.
      # @return [Data::LocaleForest] per locale, the keys no source file uses. A locale's files may also hold keys
      #   of a locale that is not configured (e.g. `en-GB` keys in `en.yml`): those are under that locale.
      def unused_locale_forest(locales: nil, strict: nil)
        locales = Array(locales).presence || self.locales
        unused_forest(locales, strict: strict?(strict))
      end

      # @param [String] locale
      # @param [Boolean, nil] strict if true, do not match dynamic keys. Defaults to `search.strict`.
      # @param used_key_names [Enumerable<String>, nil] the used keys, instead of those found in the source. Each is
      #   split on its dots, as I18n does, and compared with the locale's keys segment by segment: `"a.b"` uses
      #   `a: {b: }`, not a key with a dot in it (`"a.b": x`).
      # @return [Data::Tree::Siblings] a forest whose roots are the locale and any other locales in its files.
      def unused_tree(locale: base_locale, strict: nil, used_key_names: nil)
        strict = strict?(strict)
        forest = if used_key_names.nil?
          unused_locale_forest_for(locale, strict: strict, used_keys: used_key_tree(strict: true))
        else
          used_paths = UsedPaths.new
          used_key_names.each { |key| used_paths << KeyPath.parse(key) }
          unused_locale_forest_for(locale, strict: strict, used_paths: used_paths)
        end
        forest.to_siblings
      end

      private

      def unused_forest(locales, strict:)
        used_keys = used_key_tree(strict: true)
        locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
          forest.merge! unused_locale_forest_for(locale, strict: strict, used_keys: used_keys)
        end
      end

      # @return [Data::LocaleForest] the unused keys of each root in the locale's data: the locale itself, and any
      #   locale that is not configured. Reads the stored trees without copying them: only the selected keys are.
      # @param used_keys [Data::Tree::Siblings, nil] the key tree from {#used_key_tree}.
      # @param used_paths [UsedPaths, nil] the used keys, given instead of `used_keys`.
      def unused_locale_forest_for(locale, strict:, used_keys: nil, used_paths: nil)
        locale_str = locale.to_s
        configured_locales = locales.map(&:to_s)
        roots = data[locale].reject { |root| root.key != locale_str && configured_locales.include?(root.key) }

        roots.each_with_object(Data::LocaleForest.new) do |root, forest|
          extra_used_paths = used_paths || resolve_candidate_key_paths(
            used_keys,
            root.key,
            root: (root.key == locale_str) ? nil : root
          )
          keys = (root.children || empty_forest).select_key_paths do |path, node|
            # `used_in_expr?` matches the dynamic keys of the source with the dotted key, unlike `key_used?`:
            # `t("a.#{x}")` counts a `"a.b"` key as used. That errs on the side of keeping keys.
            plural_group_paths(path, node).none? do |group_path|
              key = group_path.to_s
              ignore_key?(key, :unused) || key_used?(group_path, used_keys, extra_used_paths) ||
                (!strict && used_in_expr?(key))
            end
          end
          # Not `other` alone from `preferences: {other:, title:}`: `remove-unused` would remove all of `preferences`
          forest.merge! root.key => collapse_plural_nodes!(keys) { |path, node|
            node.children.size == root.children.dig(*path).children.size
          }
        end
      end

      # A plural group is reported, and removed, as a whole: it is kept if one of these is used or ignored.
      # @return [Array<KeyPath>] the plural group that `path` is a form of and all the forms it may have, also those
      #   that only other locales have. Only `path` if it is not a plural form.
      def plural_group_paths(path, node)
        group = plural_group_of(path, node)
        return [path] unless group

        [group, *(PluralKeys::CLDR_CATEGORY_KEYS + PluralKeys::EXPLICIT_0_1).map { |form| group.child(form) }]
      end

      # @return [UsedPaths, nil] the candidate keys of the source that resolve in the locale, and the keys they
      #   reference. nil if there are none.
      # @param used_keys [Data::Tree::Siblings] the key tree from {#used_key_tree}
      def resolve_candidate_key_paths(used_keys, locale, root: nil)
        extra = nil
        lookup_chains(used_keys).each do |keys|
          resolved = keys.find { |key| candidate_key_value?(key, locale, root) || external_key?(key, locale) }
          next unless resolved && candidate_key_value?(resolved, locale, root)

          extra ||= UsedPaths.new
          add_resolved_key_and_references!(extra, resolved, locale, root)
        end
        override_keys(locale, root).each { |key| add_resolved_key_and_references!(extra ||= UsedPaths.new, key, locale, root) }
        extra
      end

      # Kept for the last `used_keys`, as they are the same for every locale.
      # @return [Array<Array<String>>] the lookup chains of the usages with candidate keys, each once
      def lookup_chains(used_keys)
        return @lookup_chains.last if @lookup_chains&.first.equal?(used_keys)

        chains = []
        used_keys.nodes do |node|
          next unless node.data?

          (node.data[:occurrences] || []).each do |occ|
            candidates = occ.respond_to?(:candidate_keys) ? occ.candidate_keys : nil
            next if candidates.nil? || candidates.size <= 1

            each_lookup_chain(occ) { |keys| chains << keys }
          end
        end
        chains.uniq!
        @lookup_chains = [used_keys, chains]
        chains
      end

      # Walks the keys down the locale's tree once, as an app has many chains and most of their keys do not exist.
      # @return [Array<String>] the first key that the locale has of each chain in {#optional_key_tree}
      def override_keys(locale, root)
        nodes = root ? root.children : locale_tree_view(locale)
        return [] if nodes.nil?

        # The position and key of the first one in each chain, with a nil key for one that only the external data has
        first = {}
        found = lambda do |places, key|
          places.each { |chain, position| first[chain] = [position, key] if first[chain].nil? || position < first[chain].first }
        end
        each_optional_node(nodes, optional_key_tree) { |node, places, key| found.call(places, key) if stored_value?(node) }
        each_optional_node(data.external(locale)[locale.to_s]&.children, optional_key_tree) { |_, places, _| found.call(places, nil) }
        first.each_value.filter_map(&:last).uniq
      end

      # @yieldparam node [Data::Tree::Node] a node at a key of {#optional_key_tree}
      # @yieldparam places [Array<Array(Integer, Integer)>] the places of the key in the chains
      # @yieldparam key [String]
      def each_optional_node(nodes, tree, prefix = nil, &block)
        return if nodes.nil?

        tree.each do |segment, subtree|
          node = nodes.key_to_node[segment] if segment
          next if node.nil?

          key = prefix ? "#{prefix}.#{segment}" : segment
          yield node, subtree[nil], key if subtree[nil]
          each_optional_node(node.children, subtree, key, &block)
        end
      end

      # The first key that exists in each chain counts as used.
      # @param occurrence [Scanners::Results::Occurrence] with candidate keys
      # @yieldparam keys [Array<String>] the keys that one class looks up, in order
      def each_lookup_chain(occurrence, &)
        chains = occurrence.candidate_chains if occurrence.respond_to?(:candidate_chains)
        chains ? chains.each(&) : each_spelling(occurrence.candidate_keys, &)
      end

      # The keys of a class with an acronym come in two spellings, `oauth.show.title` and `o_auth.show.title`, and only
      # the app knows which one Rails uses (see {Scanners::Extensions::RailsExtensions::ClassPaths}): the first key that
      # exists in each counts as used.
      # @yieldparam keys [Array<String>] the candidates in one spelling, all of them for other calls
      def each_spelling(candidates, &)
        first = candidates.first.delete("_")
        candidates.slice_before { |candidate| candidate.delete("_") == first }.each(&)
      end

      # @param key [String] a key from the source or a reference, split on its dots as I18n does
      def add_resolved_key_and_references!(used_paths, key, locale, root)
        visited = Set.new
        current = key
        while current.present? && visited.add?(current)
          used_paths << KeyPath.parse(current)
          current_node = candidate_node(current, locale, root)
          break unless current_node&.reference?

          current = current_node.value.to_s
        end
      end

      def candidate_key_value?(key, locale, root)
        return key_value?(key, locale) if root.nil?

        !candidate_node(key, locale, root)&.value_or_children_hash.nil?
      end

      def candidate_node(key, locale, root)
        return node(key, locale) if root.nil?

        root.children&.[](key)
      end

      # A key is considered used if it is directly used, or if one of its ancestors is used
      # (e.g. `t(:section)` covers `section.item.title`). Compared segment by segment: `t("a.b")` uses `a: {b: }`,
      # not `"a.b"`, which I18n does not find by that key, and `t(:nested)` covers `nested: {"": }`.
      # Walks the used keys' tree down the path, so that it allocates nothing for each key.
      # @param path [KeyPath]
      # @param used_keys [Data::Tree::Siblings, nil] the key tree of the keys used in the source: a key is used if it
      #   is a leaf, or has occurrences of its own (`t(:section)` next to `t("section.title")`).
      # @param extra_used_paths [UsedPaths, nil]
      def key_used?(path, used_keys, extra_used_paths)
        nodes = used_keys
        path.segments.each do |segment|
          node = nodes&.key_to_node&.[](segment)
          break unless node
          return true if node.leaf? || (node.data? && node.data[:occurrences].present?)

          nodes = node.children
        end
        extra_used_paths&.cover?(path) || false
      end

      # A set of used key paths, as nested hashes, so that looking up a key and its ancestors allocates nothing.
      class UsedPaths
        USED = Object.new.freeze
        private_constant :USED

        def initialize
          @root = {}
        end

        # @param path [KeyPath]
        def <<(path)
          path.segments.inject(@root) { |hash, segment| hash[segment] ||= {} }[USED] = true
          self
        end

        # @param path [KeyPath]
        # @return [Boolean] whether the path or one of its ancestors is in the set
        def cover?(path)
          hash = @root
          path.segments.each do |segment|
            hash = hash[segment]
            return false unless hash
            return true if hash.key?(USED)
          end
          false
        end

        # @return [Array<KeyPath>]
        def to_a
          paths = []
          collect = lambda do |hash, path|
            hash.each do |segment, child|
              next if segment.equal?(USED)

              child_path = path.child(segment)
              paths << child_path if child.key?(USED)
              collect.call(child, child_path)
            end
          end
          collect.call(@root, KeyPath::EMPTY)
          paths
        end
      end
    end
  end
end
