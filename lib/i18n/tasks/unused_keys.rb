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
          unused_locale_forest_for(locale, strict: strict, used_keys: used_key_tree(references: false))
        else
          used_paths = UsedPaths.new
          used_key_names.each { |key| used_paths << KeyPath.parse(key) }
          unused_locale_forest_for(locale, strict: strict, used_paths: used_paths)
        end
        forest.to_siblings
      end

      private

      def unused_forest(locales, strict:)
        used_keys = used_key_tree(references: false)
        calls = used_calls(used_keys)
        locales.each_with_object(Data::LocaleForest.new) do |locale, forest|
          forest.merge! unused_locale_forest_for(locale, strict: strict, used_keys: used_keys, calls: calls)
        end
      end

      # @return [Data::LocaleForest] the unused keys of each root in the locale's data: the locale itself, and any
      #   locale that is not configured. Reads the stored trees without copying them: only the selected keys are.
      # @param used_keys [Data::Tree::Siblings, nil] the key tree from {#used_key_tree}, with the keys in the source.
      # @param used_paths [UsedPaths, nil] the used keys, given instead of `used_keys`.
      # @param calls [UsedCalls, nil] the calls in the source, for `used_keys`.
      def unused_locale_forest_for(locale, strict:, used_keys: nil, used_paths: nil,
        calls: used_keys && used_calls(used_keys))
        locale_str = locale.to_s
        configured_locales = locales.map(&:to_s)
        roots = data[locale].reject { |root| root.key != locale_str && configured_locales.include?(root.key) }

        roots.each_with_object(Data::LocaleForest.new) do |root, forest|
          extra_used_paths = used_paths || calls.read_paths(key_lookup(root.key, stored: root.children))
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

      def used_calls(used_keys)
        UsedCalls.new(used_keys, locales.map { |locale| key_lookup(locale) })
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

      # The calls in the source, to find the keys that they read in each locale.
      class UsedCalls
        # @param used_keys [Data::Tree::Siblings] the key tree from {UsedKeys#used_key_tree}, with the keys in the source
        # @param lookups [Array<KeyLookup>] of all the locales
        def initialize(used_keys, lookups)
          @lookups = lookups.select(&:references?)
          # The same for each locale, so looked up once: there may be a hundred locales with references
          @steps_in_any_locale = Hash.new do |hash, candidates|
            hash[candidates] = @lookups.flat_map { |lookup| lookup.resolve(candidates).steps }.uniq
          end
          @references_in_any_locale = Hash.new do |hash, section|
            hash[section] = @lookups.flat_map { |lookup| lookup.references_under(section) }.uniq
          end
          @calls = Set.new
          add_calls(used_keys, KeyPath::EMPTY)
        end

        # The keys in the source are used as they are. These are the others: the candidate keys that the calls read in
        # the locale, and the targets of references.
        # @param lookup [KeyLookup] of the locale
        # @return [UsedPaths]
        def read_paths(lookup)
          used_paths = UsedPaths.new
          sections = Set.new
          @calls.each do |candidates|
            next if candidates.size == 1 && @lookups.empty? && !lookup.references?

            add_read_paths(used_paths, candidates, lookup, sections)
          end
          used_paths
        end

        private

        def add_calls(nodes, parent_path)
          nodes.each do |node|
            path = parent_path.child(node.key)
            occurrences = node.data[:occurrences] if node.data?
            occurrences&.each { |occurrence| each_spelling(KeyLookup.candidates(occurrence, path)) { |keys| @calls << keys } }
            add_calls(node.children, path) if node.children
          end
        end

        # The keys of a class with an acronym come in two spellings, `oauth.show.title` and `o_auth.show.title`, and only
        # the app knows which one Rails uses (see {Scanners::Extensions::RailsExtensions::ClassPaths}): the first key that
        # exists in each counts as used.
        # @yieldparam keys [Array<KeyPath>] the candidates in one spelling, all of them for other calls
        def each_spelling(candidates, &)
          first = candidates.first.to_s.delete("_")
          candidates.slice_before { |candidate| candidate.to_s.delete("_") == first }.each(&)
        end

        # @param sections [Set<KeyPath>] the sections read so far, as their references may lead back to them
        def add_read_paths(used_paths, candidates, lookup, sections)
          result = lookup.resolve(candidates)
          result.steps.each { |step| used_paths << step }
          if result.found
            section = result.steps.last
            add_section_references(used_paths, section, lookup, sections) if section && sections.add?(section)
          else
            # Another locale has a reference that this one lacks: once it is added, this locale's text for the target is used
            candidates = [result.target] if result.target
            @steps_in_any_locale[candidates].each { |step| used_paths << step }
          end
        end

        # A call that reads a section uses the targets of the references in it
        def add_section_references(used_paths, section, lookup, sections)
          (lookup.references_under(section) | @references_in_any_locale[section]).each do |reference|
            add_read_paths(used_paths, [reference], lookup, sections)
          end
        end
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
