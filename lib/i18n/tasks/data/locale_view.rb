# frozen_string_literal: true

require "set"
require "i18n/tasks/data/tree/siblings"
require "i18n/tasks/data/locale_forest"

module I18n::Tasks
  module Data
    # A read-only view of the stored locale trees, as {Data#data} holds them: their locale root nodes, not copies.
    #
    # Unlike {LocaleForest}, whose key trees have no parent, the nodes here keep their locale root as an ancestor.
    # Their `full_key` includes the locale, and calling it memoizes a key on every stored node, so this class builds
    # the keys while walking down instead. Methods that return trees copy only the nodes they select.
    #
    # Do not modify the nodes it yields.
    class LocaleView
      # @param roots [Array<Tree::Node>] locale root nodes, e.g. those of `data[locale]` for each locale.
      #   A locale may have several roots, one per locale whose files hold it (e.g. an `all.yml`).
      def initialize(roots)
        @roots = roots.to_a
      end

      # @param forests [Array<Tree::Siblings>] forests whose roots are locales, e.g. `data[locale]` for each locale.
      def self.of(forests)
        new(forests.flat_map(&:to_a))
      end

      # @return [Array<String>] the locales, in the order they were first read.
      def locales
        @roots.map(&:key).uniq
      end

      # Every leaf key, with its locale. A key held by several roots of a locale is yielded once for each.
      # @yieldparam locale [String]
      # @yieldparam key [String] the full key, without the locale
      # @yieldparam node [Tree::Node] the stored node
      def keys(&block)
        return to_enum(:keys) unless block

        @roots.each { |root| each_leaf_key(root.children, nil) { |key, node| yield root.key, key, node } if root.children }
        self
      end

      # @yieldparam (see #keys)
      # @return [LocaleForest] copies of the keys for which the block returns true, the roots of a locale merged.
      def select_keys
        @roots.each_with_object(LocaleForest.new) do |root, forest|
          next unless root.children

          matches = Set.new.compare_by_identity
          each_leaf_key(root.children, nil) do |key, node|
            next unless yield root.key, key, node

            node.walk_to_root { |ancestor| break unless matches.add?(ancestor) }
          end
          next if matches.empty?

          forest.merge! root.key => root.children.select_nodes(parent: nil) { |node| matches.include?(node) }
        end
      end

      # @return [Tree::Siblings] a forest whose roots are the locales, as {Data#data_forest} returns it.
      #   The stored roots themselves when each locale has one, else a merged copy.
      def to_siblings
        return Tree::Siblings.new(nodes: @roots) if @roots.map(&:key).uniq.size == @roots.size

        @roots.each_with_object(Tree::Siblings.new) { |root, forest| forest.merge_node!(root) }
      end

      private

      def each_leaf_key(nodes, prefix, &block)
        nodes.each do |node|
          key = prefix ? "#{prefix}.#{node.key}" : node.key
          if node.children
            each_leaf_key(node.children, key, &block)
          else
            yield key, node
          end
        end
      end
    end
  end
end
