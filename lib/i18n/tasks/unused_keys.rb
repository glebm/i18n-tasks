# frozen_string_literal: true

require "set"
require "i18n/tasks/key_path"

module I18n
  module Tasks
    module UnusedKeys
      def unused_keys(locales: nil, strict: nil)
        locales = Array(locales).presence || self.locales
        strict = strict?(strict)
        return unused_forest(locales, strict: strict) if strict

        # `used_in_expr?` scans the source again, non-strictly
        parse_cache.retain { unused_forest(locales, strict: strict) }
      end

      # @param [String] locale
      # @param [Boolean, nil] strict if true, do not match dynamic keys. Defaults to `search.strict`.
      # @param [Set<String>, nil] used_key_names dotted used keys (parsed into paths).
      def unused_tree(locale: base_locale, strict: nil, used_key_names: nil)
        strict = strict?(strict)
        if used_key_names.nil?
          used = used_tree(strict: true)
          unused_tree_for_locale(locale, strict: strict, used: used, base_used_key_paths: used_key_paths_set(used))
        else
          unused_tree_for_locale(locale, strict: strict, used_key_paths: used_key_names.to_set { |key| KeyPath.parse(key) })
        end
      end

      private

      def unused_forest(locales, strict:)
        used = used_tree(strict: true)
        base_used_key_paths = used_key_paths_set(used)
        locales.map do |locale|
          unused_tree_for_locale(locale, strict: strict, used: used, base_used_key_paths: base_used_key_paths)
        end.compact.reduce(:merge!)
      end

      def used_key_paths_set(used)
        used.key_paths.to_set { |path, _node| path }
      end

      def unused_tree_for_locale(locale, strict:, used: nil, base_used_key_paths: nil, used_key_paths: nil)
        locale_str = locale.to_s
        configured_locales = locales.map(&:to_s)
        roots = data[locale].reject { |root| root.key != locale_str && configured_locales.include?(root.key) }
        return empty_forest if roots.empty?

        roots.map do |root|
          root_used_key_paths = used_key_paths || resolve_candidate_key_paths(
            used,
            root.key,
            base_used_key_paths,
            root: (root.key == locale_str) ? nil : root
          )
          collapse_plural_nodes!(root.to_siblings.select_keys do |key, node|
            depluralized_key = depluralize_key(key, root.key)
            # depluralize_key returns either the key or its parent key
            path = node.key_path(root: false)
            path = path.parent if depluralized_key != key
            !ignore_key?(key, :unused) &&
              (strict || !(used_in_expr?(key) || used_in_expr?(depluralized_key))) &&
              !key_used?(path, root_used_key_paths)
          end)
        end.reduce(:merge!)
      end

      def resolve_candidate_key_paths(used, locale, base_used_key_paths, root: nil)
        extra = nil
        used.nodes do |node|
          next unless node.data?

          (node.data[:occurrences] || []).each do |occ|
            candidates = occ.respond_to?(:candidate_keys) ? occ.candidate_keys : nil
            next if candidates.nil? || candidates.size <= 1

            resolved = candidates.find { |candidate| candidate_key_value?(candidate, locale, root) || external_key?(candidate, locale) }
            next unless resolved && candidate_key_value?(resolved, locale, root)

            extra ||= base_used_key_paths.dup
            add_resolved_key_and_references!(extra, resolved, locale, root)
          end
        end
        extra || base_used_key_paths
      end

      def add_resolved_key_and_references!(used_key_paths, key, locale, root)
        visited = Set.new
        current = key
        while current.present? && visited.add?(current)
          used_key_paths << KeyPath.parse(current)
          used_key_paths << KeyPath.parse(depluralize_key(current, locale))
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
      # (e.g. `t(:section)` covers `section.item.title`).
      # @param path [KeyPath]
      # @param used_key_paths [Set<KeyPath>]
      def key_used?(path, used_key_paths)
        used_key_paths.include?(path) || path.ancestors.any? { |ancestor| used_key_paths.include?(ancestor) }
      end
    end
  end
end
