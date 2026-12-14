# frozen_string_literal: true

require "i18n/tasks/data/tree/node"
require "i18n/tasks/data/tree/siblings"

module I18n::Tasks
  module Data
    # A map of locale => key tree.
    #
    # Each key tree is a parentless {Tree::Siblings} whose top-level keys are the first segment of an i18n key,
    # never the locale: `forest["en"].get("common.save")`, and `node.full_key` is `"common.save"`.
    #
    # Contrast with the "forest" {Tree::Siblings} used elsewhere, whose roots are the locales and where every call
    # site has to know whether the first key segment is a locale (`root: true/false`, `node.root.key`, ...).
    #
    # Caveat: {Tree::Traversal}'s methods default to `root: false`, which drops the first key segment.
    # On a key tree, pass `root: true`, or use the locale-aware methods below that do it for you.
    class LocaleForest
      include Enumerable

      Siblings = Tree::Siblings
      Node = Tree::Node

      # @param trees [Hash{String => Siblings}] locale => key tree. The trees are taken as-is (not copied).
      def initialize(trees = {})
        @trees = {}
        trees.each { |locale, tree| self[locale] = tree }
      end

      # @return [Siblings, nil] the key tree of the locale.
      def [](locale)
        @trees[locale.to_s]
      end

      # @param tree [Siblings] a key tree (no parent). Not copied.
      def []=(locale, tree)
        @trees[locale.to_s] = self.class.check_key_tree!(tree)
      end

      # @return [Siblings] the key tree of the locale, created empty if absent.
      def fetch_or_create(locale)
        @trees[locale.to_s] ||= Siblings.new
      end

      def locales
        @trees.keys
      end

      def locale?(locale)
        @trees.key?(locale.to_s)
      end

      # @yieldparam locale [String]
      # @yieldparam tree [Siblings]
      def each_locale(&block)
        return to_enum(:each_locale) { @trees.size } unless block

        @trees.each(&block)
        self
      end
      alias_method :each, :each_locale

      # @yieldreturn [Siblings] the new key tree of the locale
      # @return [LocaleForest]
      def map_locales
        self.class.new(@trees.to_h { |locale, tree| [locale, yield(locale, tree)] })
      end

      # @return [Boolean] whether there are no keys in any locale (empty trees count as empty).
      def empty?
        @trees.each_value.all?(&:empty?)
      end

      # Every leaf key with its locale.
      # @yieldparam locale [String]
      # @yieldparam path [KeyPath] the key, without the locale. A blank or dotted segment is kept as it is:
      #   `forest[locale].dig(*path)` is the node. Use `path.to_s` for display and key patterns.
      # @yieldparam node [Tree::Node]
      def keys(&block)
        return to_enum(:keys) unless block

        @trees.each do |locale, tree|
          tree.key_paths { |path, node| yield locale, path, node }
        end
        self
      end

      # @return [Integer] the number of leaf keys over all the locales.
      def key_count
        @trees.each_value.sum { |tree| tree.leaves.count }
      end

      # @yieldparam (see #keys)
      # @return [LocaleForest] a new forest with the keys for which the block returns true.
      def select_keys(&block)
        map_locales { |locale, tree| tree.select_key_paths { |path, node| block.call(locale, path, node) } }
      end

      # @yieldparam (see #keys)
      # @return [self] with only the keys for which the block returns true.
      def select_keys!(&block)
        @trees.each { |locale, tree| tree.select_key_paths! { |path, node| block.call(locale, path, node) } }
        self
      end

      # @param other [LocaleForest, Hash{String => Siblings}]
      # @return [self]
      def merge!(other)
        other.each do |locale, tree|
          # The keys in warnings start with the locale, as in a forest whose roots are the locales
          fetch_or_create(locale).merge!(self.class.check_key_tree!(tree), warn_key_prefix: locale)
        end
        self
      end

      # @return [LocaleForest] a new forest. The trees of `self` are copied, those of `other` are merged in.
      def merge(other)
        dup.merge!(other)
      end

      def initialize_copy(other)
        super
        @trees = other.each_locale.to_h { |locale, tree| [locale, tree.derive] }
      end

      # @return [Hash{String => Hash}] locale => nested hash of the key tree.
      def to_hash(sort = false)
        @trees.to_h { |locale, tree| [locale, tree.to_hash(sort)] }
      end

      # Adapter to code that works on forests whose roots are locales.
      # @param keep_empty [Boolean] whether a locale with an empty tree becomes an empty root node.
      # @return [Siblings] a new forest whose roots are the locales.
      def to_siblings(keep_empty: false)
        roots = @trees.filter_map do |locale, tree|
          next if tree.empty? && !keep_empty

          Node.new(key: locale, children: tree)
        end
        Siblings.new(nodes: roots)
      end

      def inspect
        return Rainbow("{∅}").faint if @trees.empty?

        @trees.map { |locale, tree| "#{Rainbow(locale).bright}:\n#{tree.map { |n| n.inspect(1) }.join("\n")}" }
          .join("\n")
      end

      class << self
        # Adapter from code that works on forests whose roots are locales.
        # @param forest [Siblings] a forest whose root keys are locales.
        # @return [LocaleForest] the roots' children, copied and detached from the roots.
        def from_siblings(forest)
          new(forest.to_h { |root| [root.key, detach(root.children)] })
        end

        # @param siblings [Siblings, nil] children of some node.
        # @return [Siblings] a parentless copy, i.e. a key tree.
        def detach(siblings)
          siblings ? siblings.derive(parent: nil) : Siblings.new
        end

        def check_key_tree!(tree)
          fail ArgumentError, "expected a Siblings key tree, got #{tree.class}" unless tree.is_a?(Siblings)
          if tree.parent
            fail ArgumentError,
              "a key tree must not have a parent (got children of #{tree.parent.key.inspect}); " \
              "use LocaleForest.from_siblings or .detach"
          end

          tree
        end
      end
    end
  end
end
