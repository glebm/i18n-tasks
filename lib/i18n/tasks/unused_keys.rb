# frozen_string_literal: true

require "set"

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
      def unused_tree(locale: base_locale, strict: nil, used_key_names: nil)
        strict = strict?(strict)
        if used_key_names.nil?
          used = used_tree(strict: true)
          unused_tree_for_locale(locale, strict: strict, used: used, base_used_key_names: used.key_names.to_set)
        else
          unused_tree_for_locale(locale, strict: strict, used_key_names: used_key_names)
        end
      end

      private

      def unused_forest(locales, strict:)
        used = used_tree(strict: true)
        base_used_key_names = used.key_names.to_set
        locales.map do |locale|
          unused_tree_for_locale(locale, strict: strict, used: used, base_used_key_names: base_used_key_names)
        end.compact.reduce(:merge!)
      end

      def unused_tree_for_locale(locale, strict:, used: nil, base_used_key_names: nil, used_key_names: nil)
        locale_str = locale.to_s
        configured_locales = locales.map(&:to_s)
        roots = data[locale].reject { |root| root.key != locale_str && configured_locales.include?(root.key) }
        return empty_forest if roots.empty?

        roots.map do |root|
          root_used_key_names = used_key_names || resolve_candidate_key_names(
            used,
            root.key,
            base_used_key_names,
            root: (root.key == locale_str) ? nil : root
          )
          collapse_plural_nodes!(root.to_siblings.select_keys do |key, _node|
            depluralized_key = depluralize_key(key, root.key)
            !ignore_key?(key, :unused) &&
              (strict || !(used_in_expr?(key) || used_in_expr?(depluralized_key))) &&
              !key_used?(depluralized_key, root_used_key_names)
          end)
        end.reduce(:merge!)
      end

      def resolve_candidate_key_names(used, locale, base_used_key_names, root: nil)
        extra = nil
        used.nodes do |node|
          next unless node.data?

          (node.data[:occurrences] || []).each do |occ|
            candidates = occ.respond_to?(:candidate_keys) ? occ.candidate_keys : nil
            next if candidates.nil? || candidates.size <= 1

            if occ.respond_to?(:optional?) && occ.optional?
              # Every existing candidate may be used, e.g. both `time.formats.default` and `date.formats.default`.
              candidates.each do |candidate|
                next unless candidate_key_value?(candidate, locale, root)

                extra ||= base_used_key_names.dup
                add_resolved_key_and_references!(extra, candidate, locale, root)
              end
              next
            end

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
          used_key_names << depluralize_key(current, locale)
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
