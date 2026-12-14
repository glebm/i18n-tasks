# frozen_string_literal: true

require "set"

module I18n
  module Tasks
    module UnusedKeys
      # @return [Data::Tree::Siblings] a forest whose roots are the locales.
      #   Adapter for {#unused_locale_forest}, which new code should use.
      def unused_keys(locales: nil, strict: nil)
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
      # @return [Data::Tree::Siblings] a forest whose roots are the locale and any other locales in its files.
      def unused_tree(locale: base_locale, strict: nil, used_key_names: nil)
        strict = strict?(strict)
        forest = if used_key_names.nil?
          used = used_tree(strict: true)
          unused_locale_forest_for(locale, strict: strict, used: used, base_used_paths: used_key_paths(used))
        else
          unused_locale_forest_for(locale, strict: strict,
            used_paths: used_key_names.to_set { |key| KeyPath.parse(key) })
        end
        forest.to_siblings
      end

      private

      def unused_forest(locales, strict:)
        used = used_tree(strict: true)
        base_used_paths = used_key_paths(used)
        locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
          forest.merge! unused_locale_forest_for(locale, strict: strict, used: used, base_used_paths: base_used_paths)
        end
      end

      # @param used [Data::Tree::Siblings] the forest from {#used_tree}, with the `used` root.
      # @return [Set<KeyPath>] the paths of the used keys, as the source scanners split them.
      def used_key_paths(used)
        used.each_with_object(Set.new) do |root, paths|
          root.children&.key_paths { |path, _node| paths << path }
        end
      end

      # @return [Data::LocaleForest] the unused keys of each root in the locale's data: the locale itself, and any
      #   locale that is not configured. Reads the stored trees without copying them: only the selected keys are.
      # @param base_used_paths [Set<KeyPath>] the used keys, without the candidate keys resolved for each locale.
      # @param used_paths [Set<KeyPath>, nil] the used keys, given instead of `used` and `base_used_paths`.
      def unused_locale_forest_for(locale, strict:, used: nil, base_used_paths: nil, used_paths: nil)
        locale_str = locale.to_s
        configured_locales = locales.map(&:to_s)
        roots = data[locale].reject { |root| root.key != locale_str && configured_locales.include?(root.key) }

        roots.each_with_object(Data::LocaleForest.new) do |root, forest|
          root_used_paths = used_paths || resolve_candidate_key_names(
            used,
            root.key,
            base_used_paths,
            root: (root.key == locale_str) ? nil : root
          )
          keys = (root.children || empty_forest).select_key_paths do |path, node|
            depluralized = depluralize_path_in(path, node)
            !ignore_key?(path.to_s, :unused) &&
              (strict || !(used_in_expr?(path.to_s) || used_in_expr?(depluralized.to_s))) &&
              !key_used?(depluralized, root_used_paths)
          end
          forest.merge! root.key => collapse_plural_nodes!(keys)
        end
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

      # @return [Set<KeyPath>] `base_used_paths` and the candidate keys that resolve in the locale
      def resolve_candidate_key_names(used, locale, base_used_paths, root: nil)
        extra = nil
        used.nodes do |node|
          next unless node.data?

          (node.data[:occurrences] || []).each do |occ|
            candidates = occ.respond_to?(:candidate_keys) ? occ.candidate_keys : nil
            next if candidates.nil? || candidates.size <= 1

            resolved = candidates.find { |candidate| candidate_key_value?(candidate, locale, root) || external_key?(candidate, locale) }
            next unless resolved && candidate_key_value?(resolved, locale, root)

            extra ||= base_used_paths.dup
            add_resolved_key_and_references!(extra, resolved, locale, root)
          end
        end
        extra || base_used_paths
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
      # @param path [KeyPath]
      # @param used_paths [Set<KeyPath>]
      def key_used?(path, used_paths)
        used_paths.include?(path) || path.ancestors.any? { |ancestor| used_paths.include?(ancestor) }
      end
    end
  end
end
