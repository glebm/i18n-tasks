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
          unused_locale_forest_for(locale, strict: strict, used: used, base_used_key_names: used.key_names.to_set)
        else
          unused_locale_forest_for(locale, strict: strict, used_key_names: used_key_names)
        end
        forest.to_siblings
      end

      private

      def unused_forest(locales, strict:)
        used = used_tree(strict: true)
        base_used_key_names = used.key_names.to_set
        locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
          forest.merge! unused_locale_forest_for(locale, strict: strict, used: used,
            base_used_key_names: base_used_key_names)
        end
      end

      # @return [Data::LocaleForest] the unused keys of each root in the locale's data: the locale itself, and any
      #   locale that is not configured. Reads the stored trees without copying them: only the selected keys are.
      def unused_locale_forest_for(locale, strict:, used: nil, base_used_key_names: nil, used_key_names: nil)
        locale_str = locale.to_s
        configured_locales = locales.map(&:to_s)
        roots = data[locale].reject { |root| root.key != locale_str && configured_locales.include?(root.key) }

        roots.each_with_object(Data::LocaleForest.new) do |root, forest|
          root_used_key_names = used_key_names || resolve_candidate_key_names(
            used,
            root.key,
            base_used_key_names,
            root: (root.key == locale_str) ? nil : root
          )
          keys = (root.children || empty_forest).select_keys(root: false) do |key, node|
            depluralized_key = depluralize_key_in(key, node)
            !ignore_key?(key, :unused) &&
              (strict || !(used_in_expr?(key) || used_in_expr?(depluralized_key))) &&
              !key_used?(depluralized_key, root_used_key_names)
          end
          forest.merge! root.key => collapse_plural_nodes!(keys)
        end
      end

      # {#depluralize_key} for a key whose node is in hand: looks for the plural forms next to `node`, then in the
      # base locale. Taking the parent node, not looking the group up by key, works for blank and dotted segments
      # (`nested.""`, `"a.b"`), which a key split on its dots does not find. For a locale that is not configured,
      # e.g. `en-GB` keys in `en.yml`, `data[locale]` would also read every file of that locale again, and with
      # `data.read` paths without `%{locale}` that is every file.
      # @param node [Data::Tree::Node, nil] the node of `key`, nil if there is none
      def depluralize_key_in(key, node)
        return key if key !~ PluralKeys::PLURAL_KEY_RE

        parent_key = key[0..-(last_key_part(key).length + 2)]
        nodes = node&.parent&.children.presence || tree("#{base_locale}.#{parent_key}")
        (nodes && plural_forms?(nodes)) ? parent_key : key
      end

      def resolve_candidate_key_names(used, locale, base_used_key_names, root: nil)
        extra = nil
        used.nodes do |node|
          next unless node.data?

          (node.data[:occurrences] || []).each do |occ|
            candidates = occ.respond_to?(:candidate_keys) ? occ.candidate_keys : nil
            next if candidates.nil? || candidates.size <= 1

            resolved = candidates.find { |candidate| candidate_key_value?(candidate, locale, root) || external_key?(candidate, locale) }
            next unless resolved && candidate_key_value?(resolved, locale, root)

            extra ||= base_used_key_names.dup
            add_resolved_key_and_references!(extra, resolved, locale, root)
          end
        end
        extra || base_used_key_names
      end

      def add_resolved_key_and_references!(used_key_names, key, locale, root)
        visited = Set.new
        current = key
        while current.present? && visited.add?(current)
          used_key_names << current
          current_node = candidate_node(current, locale, root)
          # without a node, look for the plural group by key in the locale first, then in the base locale
          used_key_names << if root || current_node
            depluralize_key_in(current, current_node)
          else
            depluralize_key(current, locale)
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
      # (e.g. `t(:section)` covers `section.item.title`).
      def key_used?(key, used_key_names)
        return true if used_key_names.include?(key)

        ancestor = key
        loop do
          next_ancestor = ancestor.sub(/\.[^.]+\z/, "")
          break if next_ancestor == ancestor

          return true if used_key_names.include?(next_ancestor)

          ancestor = next_ancestor
        end

        false
      end
    end
  end
end
