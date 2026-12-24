# frozen_string_literal: true

require "set"

module I18n
  module Tasks
    module UnusedKeys
      # @deprecated Use {#unused_locale_forest}, and `to_siblings` on it for a forest whose roots are the locales.
      # @return [Data::Tree::Siblings] a forest whose roots are the locales. Adapter for {#unused_locale_forest}.
      #   Specs that apps copied from the templates before they used {#unused_locale_forest} call it.
      def unused_keys(locales: nil, strict: nil)
        warn_deprecated_method "unused_keys", "unused_locale_forest (same keyword arguments)",
          I18n::Tasks::Logging::SIBLINGS_ADAPTER_NOTE
        unused_locale_forest(locales: locales, strict: strict).to_siblings
      end

      # @param [Boolean, nil] strict if true, do not match dynamic keys. Defaults to `search.strict`.
      # @return [Data::LocaleForest] per locale, the keys no source file uses. A locale's files may also hold keys
      #   of a locale that is not configured (e.g. `en-GB` keys in `en.yml`): those are under that locale.
      def unused_locale_forest(locales: nil, strict: nil)
        locales = Array(locales).presence || self.locales
        strict = strict?(strict)
        return unused_forest(locales, strict: strict) if strict

        # `used_in_expr?` scans the source again, non-strictly
        parse_cache.retain { unused_forest(locales, strict: strict) }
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
            next false if ignore_key?(key = path.to_s, :unused)

            depluralized = depluralize_path_in(path, node)
            # Matches the dynamic keys of the source with the dotted key, unlike `key_used?`: `t("a.#{x}")` counts a
            # `"a.b"` key as used. That errs on the side of keeping keys.
            next false if !strict && (used_in_expr?(key) || (!depluralized.equal?(path) && used_in_expr?(depluralized.to_s)))

            next false if key_used?(depluralized, used_keys, extra_used_paths)

            # A plural group is reported, and removed, as a whole: it is kept if any of its forms is used or ignored
            group = plural_group_path(path, depluralized, node)
            !(group && plural_form_kept?(group, used_keys, extra_used_paths, strict: strict))
          end
          # `remove-unused` removes all of a collapsed group, so only those with every stored key selected are
          forest.merge! root.key => collapse_plural_nodes!(keys) { |node| all_children_selected?(node, root) }
        end
      end

      # @param node [Data::Tree::Node] a node of a tree selected from the keys under `root`
      # @return [Boolean] whether it has all the children it has in the data, e.g. not if only `other` was selected
      #   from `preferences: {other:, title:}`
      def all_children_selected?(node, root)
        path = []
        node.walk_to_root { |ancestor| path.unshift(ancestor.key) }
        node.children.size == root.children.dig(*path).children.size
      end

      # {#depluralize_key} for a key whose node is in hand: looks for the plural forms next to `node`, then in the
      # base locale. Taking the parent node, not looking the group up by key, works for blank and dotted segments
      # (`nested.""`, `"a.b"`), which a key split on its dots does not find. For a locale that is not configured,
      # e.g. `en-GB` keys in `en.yml`, `data[locale]` would also read every file of that locale again, and with
      # `data.read` paths without `%{locale}` that is every file.
      # @param path [KeyPath] the path of the key, without the locale
      # @param node [Data::Tree::Node, nil] the node of `path`, nil if there is none
      # @return [KeyPath] the path of the plural group if `path` is one of its forms, else `path`
      def depluralize_path_in(path, node)
        return path unless path.size > 1 && PluralKeys::PLURAL_KEY_SUFFIXES.include?(path.last)

        nodes = node&.parent&.children.presence || data[base_locale].dig(base_locale, *path.parent)&.children
        (nodes && plural_forms?(nodes)) ? path.parent : path
      end

      # @param depluralized [KeyPath] the result of {#depluralize_path_in} for `path`
      # @return [KeyPath, nil] the path of the plural group that `path` is a form of, also for the explicit `0` and `1`
      #   forms, which are not depluralized. nil if it is not a plural form.
      def plural_group_path(path, depluralized, node)
        return depluralized unless depluralized.equal?(path)

        path.parent if path.size > 1 && plural_suffix?(node.key) && plural_forms?(node.parent.children)
      end

      # @param group [KeyPath] the path of a plural group
      # @return [Boolean] whether the source uses one of its forms by its own key, e.g. `t("cats.one")`, or
      #   `ignore_unused` lists one. `cats.{one,other}` there also keeps the `few` of a locale that has it.
      def plural_form_kept?(group, used_keys, extra_used_paths, strict:)
        (PluralKeys::CLDR_CATEGORY_KEYS + PluralKeys::EXPLICIT_0_1).any? do |form|
          path = group.child(form)
          key_used?(path, used_keys, extra_used_paths) || ignore_key?(path.to_s, :unused) ||
            (!strict && used_in_expr?(path.to_s))
        end
      end

      # @return [UsedPaths, nil] the candidate keys of the source that resolve in the locale, and the keys they
      #   reference. nil if there are none.
      # @param used_keys [Data::Tree::Siblings] the key tree from {#used_key_tree}
      def resolve_candidate_key_paths(used_keys, locale, root: nil)
        extra = nil
        used_keys.nodes do |node|
          next unless node.data?

          (node.data[:occurrences] || []).each do |occ|
            candidates = occ.respond_to?(:candidate_keys) ? occ.candidate_keys : nil
            next if candidates.nil? || candidates.size <= 1

            resolved = candidates.find { |candidate| candidate_key_value?(candidate, locale, root) || external_key?(candidate, locale) }
            next unless resolved && candidate_key_value?(resolved, locale, root)

            extra ||= UsedPaths.new
            add_resolved_key_and_references!(extra, resolved, locale, root)
          end
        end
        extra
      end

      # @param key [String] a key from the source or a reference, split on its dots as I18n does
      def add_resolved_key_and_references!(used_paths, key, locale, root)
        visited = Set.new
        current = key
        while current.present? && visited.add?(current)
          path = KeyPath.parse(current)
          used_paths << path
          current_node = candidate_node(current, locale, root)
          # without a node, look for the plural group by key in the locale first, then in the base locale
          used_paths << if root || current_node
            depluralize_path_in(path, current_node)
          else
            KeyPath.parse(depluralize_key(current, locale))
          end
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
