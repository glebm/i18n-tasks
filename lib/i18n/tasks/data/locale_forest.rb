# frozen_string_literal: true

require "i18n/tasks/command_error"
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
      include ::I18n::Tasks::SplitKey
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
        merge_trees!(other, warn: true)
      end

      # Like {#merge!}, without warning when a leaf gets children: for merging reports (e.g. the missing keys of each
      # type) rather than data, where a key and keys under it may both be reported.
      # @param other (see #merge!)
      # @return [self]
      def merge_quietly!(other)
        merge_trees!(other, warn: false)
      end

      # @return [LocaleForest] a new forest. The trees of `self` are copied, those of `other` are merged in.
      def merge(other)
        dup.merge!(other)
      end

      def initialize_copy(other)
        super
        @trees = other.each_locale.to_h { |locale, tree| [locale, tree.derive] }
      end

      # Moves, copies or removes the keys that match `from_pattern` in every locale, as `Siblings#mv_key!` does with
      # `root: false` on a forest whose roots are the locales, and updates the references to them in every locale.
      #
      # As there, a pattern that matches a locale itself (e.g. `rm de`) applies to its whole tree: removing it drops
      # the locale from the forest, so it is not written, and moving it nests the tree under the new key.
      #
      # @param from_pattern [Regexp] matched against the keys without the locale
      # @param to_pattern [String] the new key, with `\\1`-style references to the groups of `from_pattern`;
      #   empty to remove the keys
      # @param retain [Boolean] copy rather than move
      # @return [Hash{String => String, nil}] old key => new key, or nil when removed, in the order the keys were met
      def mv_key!(from_pattern, to_pattern, retain: false) # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
        old_key_to_new_key = {}
        moves = @trees.map do |locale, tree|
          moved = Siblings.new
          # By identity: a node is removed if it is one of these, and a Set finds it at once in a large tree
          moved_nodes = Set.new.compare_by_identity
          move = lambda do |key, node, match|
            if to_pattern.empty?
              old_key_to_new_key[key] = nil
              next
            end
            new_key = to_pattern.gsub(/\\\d+/) { |m| match[m[1..].to_i] }
            if new_key.empty?
              fail ::I18n::Tasks::CommandError, "#{key} would move to an empty key (#{to_pattern.inspect} with its groups). " \
                                 "Nothing was changed. To remove keys, use rm."
            end
            old_key_to_new_key[key] = new_key
            moved.merge!(Siblings.new.tap { |forest| forest[new_key] = node.derive(key: split_key(new_key).last) },
              warn_key_prefix: locale)
          end
          locale_matched = from_pattern.match(locale)
          move.call(locale, Node.new(key: locale, children: tree), locale_matched) if locale_matched
          each_node_with_key(tree) do |key, node|
            match = from_pattern.match(key)
            next unless match

            moved_nodes << node
            move.call(key, node, match)
          end
          [locale, tree, moved, moved_nodes, locale_matched]
        end
        # Adjust references
        @trees.each_value do |tree|
          tree.nodes do |node|
            next unless node.reference?

            new_target = old_key_to_new_key[node.value.to_s]
            node.value = new_target.to_sym if new_target
          end
        end
        unless retain
          moves.each do |locale, tree, _moved, moved_nodes, locale_matched|
            next @trees.delete(locale) if locale_matched
            next if moved_nodes.empty?

            tree.remove_nodes_and_emptied_ancestors!(moved_nodes)
            # An emptied locale goes last, as a locale root removed and added back did
            @trees[locale] = @trees.delete(locale) if tree.empty?
          end
        end
        moves.each do |locale, _tree, moved, _nodes, _matched|
          fetch_or_create(locale).merge!(moved, warn_key_prefix: locale) unless moved.empty?
        end
        old_key_to_new_key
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

      # Like {#to_siblings}, but puts the key trees under the locale roots in place instead of copying them.
      # The forest must not be used afterwards.
      # @param keep_empty (see #to_siblings)
      # @return [Siblings] a forest whose roots are the locales.
      def to_siblings!(keep_empty: false)
        roots = @trees.filter_map do |locale, tree|
          next if tree.empty? && !keep_empty

          Node.new(key: locale).tap { |root| root.children = tree.adopt!(root) }
        end
        @trees = {}
        Siblings.new(nodes: roots)
      end

      def inspect
        return Rainbow("{∅}").faint if @trees.empty?

        @trees.map { |locale, tree| "#{Rainbow(locale).bright}:\n#{tree.map { |n| n.inspect(1) }.join("\n")}" }
          .join("\n")
      end

      private

      def merge_trees!(other, warn:)
        other.each do |locale, tree|
          # The keys in warnings start with the locale, as in a forest whose roots are the locales
          fetch_or_create(locale).merge!(self.class.check_key_tree!(tree), warn_key_prefix: locale, warn: warn)
        end
        self
      end

      # Every node of the tree with its full key, pre-order, building the keys while walking down instead of with
      # `Node#full_key`, which would memoize them on the nodes.
      def each_node_with_key(nodes, prefix = nil, &block)
        nodes.each do |node|
          key = prefix ? "#{prefix}.#{node.key}" : node.key
          yield key, node
          each_node_with_key(node.children, key, &block) if node.children
        end
      end

      public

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
