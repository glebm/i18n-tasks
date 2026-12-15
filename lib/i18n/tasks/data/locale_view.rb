# frozen_string_literal: true

require "i18n/tasks/data/tree/siblings"
require "i18n/tasks/data/locale_forest"

module I18n::Tasks
  module Data
    # A read-only view of the stored locale trees, as {Data#data} holds them: their locale root nodes, not copies.
    #
    # Unlike {LocaleForest}, whose key trees have no parent, the nodes here keep their locale root as an ancestor.
    # Their `full_key` includes the locale, and calling it memoizes a key on every stored node, so this class builds
    # the key paths while walking down instead. Methods that return a {LocaleForest} copy only the nodes they select.
    #
    # The nodes it yields or returns may be the stored nodes: callers must not modify them.
    class LocaleView
      # @param locales [Array<String>] the locales whose files to read, in order.
      # @yieldparam locale [String]
      # @yieldreturn [Tree::Siblings] the stored forest of the locale's files, whose roots are locales,
      #   e.g. `data[locale]`. A locale may be held by the files of several locales (e.g. an `all.yml`).
      def initialize(locales, &forest_of)
        @locales = locales
        @forest_of = forest_of
      end

      # @return [Array<Tree::Node>] every stored locale root, in the order the files were read.
      def stored_roots
        @stored_roots ||= @locales.flat_map { |locale| @forest_of.call(locale).to_a }
      end

      # Each locale once, with its stored root, or a merged copy of its roots when several files hold it.
      # Reads and merges the locales in order, so that merge warnings come in the same order as from
      # {Data#data_forest}.
      # @return [Array<Tree::Node>] the roots. Do not modify them.
      def roots
        @roots ||= begin
          merged = @merged_roots = Tree::Siblings.new
          @locales.each_with_object({}) do |locale, roots|
            @forest_of.call(locale).each do |root|
              if !roots.key?(root.key)
                roots[root.key] = root
              else
                merged.merge_node!(roots[root.key]) unless merged.key_to_node.key?(root.key)
                merged.merge_node!(root)
                roots[root.key] = merged.key_to_node[root.key]
              end
            end
          end.values
        end
      end

      # A copy of each locale's tree, as `LocaleForest.from_siblings(to_siblings)` would make, but copying each stored
      # node once: the merged copy of a locale held by several files is taken as it is, and merged again on next use.
      # If a {#roots} or {#to_siblings} result was taken from this view before, it may still hold the merged copies, so
      # they are copied again instead.
      # @return [LocaleForest]
      def to_locale_forest
        merged_roots = @roots ? Tree::Siblings.new : nil
        roots.each_with_object(LocaleForest.new) do |root, forest|
          forest[root.key] = if (merged_roots || @merged_roots).key_to_node[root.key].equal?(root)
            root.children ? root.children.adopt!(nil) : Tree::Siblings.new
          else
            LocaleForest.detach(root.children)
          end
        end.tap { @roots = @merged_roots = nil }
      end

      # @return [Tree::Siblings] a forest whose roots are the locales, as {Data#data_forest} returns it,
      #   but holding the stored roots where a locale has only one. Do not modify it.
      def to_siblings
        Tree::Siblings.new(nodes: roots)
      end

      # Every leaf key, with its locale. A key held by several stored roots of a locale is yielded once for each.
      # @yieldparam locale [String]
      # @yieldparam path [KeyPath] the key, without the locale, as in {LocaleForest#keys}
      # @yieldparam node [Tree::Node] the stored node
      def keys(&block)
        return to_enum(:keys) unless block

        stored_roots.each do |root|
          root.children&.key_paths { |path, node| yield root.key, path, node }
        end
        self
      end

      # @yieldparam (see #keys)
      # @return [LocaleForest] copies of the keys for which the block returns true, the roots of a locale merged.
      def select_keys
        fail ArgumentError, "select_keys needs a block" unless block_given?

        stored_roots.each_with_object(LocaleForest.new) do |root, forest|
          next unless root.children

          selected = root.children.select_key_paths { |path, node| yield root.key, path, node }
          next if selected.empty?

          forest.locale?(root.key) ? forest.merge!(root.key => selected) : forest[root.key] = selected
        end
      end
    end
  end
end
