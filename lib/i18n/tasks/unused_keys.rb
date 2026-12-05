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
          used_key_names = resolve_candidate_key_names(used, locale, used.key_names.to_set)
        end
        collapse_plural_nodes!(data[locale].select_keys do |key, _node|
          depluralized_key = depluralize_key(key, locale)
          !ignore_key?(key, :unused) &&
            (strict || !(used_in_expr?(key) || used_in_expr?(depluralized_key))) &&
            !key_used?(depluralized_key, used_key_names)
        end)
      end

      private

      def unused_forest(locales, strict:)
        used = used_tree(strict: true)
        base_used_key_names = used.key_names.to_set
        locales.map do |locale|
          used_key_names = resolve_candidate_key_names(used, locale, base_used_key_names)
          unused_tree(locale: locale, strict: strict, used_key_names: used_key_names)
        end.compact.reduce(:merge!)
      end

      def resolve_candidate_key_names(used, locale, base_used_key_names)
        extra = nil
        used.leaves do |node|
          (node.data[:occurrences] || []).each do |occ|
            candidates = occ.respond_to?(:candidate_keys) ? occ.candidate_keys : nil
            next if candidates.nil? || candidates.size <= 1

            resolved = candidates.find { |candidate| key_value?(candidate, locale) }
            next unless resolved

            extra ||= base_used_key_names.dup
            extra << resolved
            extra << depluralize_key(resolved, locale)
          end
        end
        extra || base_used_key_names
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
