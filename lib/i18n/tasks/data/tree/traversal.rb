# frozen_string_literal: true

require "set"
require "i18n/tasks/key_path"

module I18n::Tasks
  module Data::Tree
    # Any Enumerable that yields nodes can mix in this module
    module Traversal # rubocop:disable Metrics/ModuleLength
      def nodes(&)
        depth_first(&)
      end

      def leaves(&visitor)
        return to_enum(:leaves) unless visitor

        nodes do |node|
          visitor.yield(node) if node.leaf?
        end
        self
      end

      def levels(&block)
        return to_enum(:levels) unless block

        nodes = to_nodes
        unless nodes.empty?
          block.yield nodes
          if nodes.size == 1
            node = first
            node.children.levels(&block) if node.children?
          else
            Nodes.new(nodes: nodes.children).levels(&block)
          end
        end
        self
      end

      def breadth_first(&visitor)
        return to_enum(:breadth_first) unless visitor

        levels do |nodes|
          nodes.each { |node| visitor.yield(node) }
        end
        self
      end

      def depth_first(&visitor)
        return to_enum(:depth_first) unless visitor

        each do |node|
          visitor.yield node
          next unless node.children?

          node.children.each do |child|
            child.depth_first(&visitor)
          end
        end
        self
      end

      # @option root include root in full key
      # Yields the same keys as `node.full_key(root: root)` for each leaf, but builds them while walking down, each
      # from its parent's key instead of from the root.
      def keys(root: false, &visitor)
        return to_enum(:keys, root: root) unless visitor

        each { |node| Traversal.each_leaf_key(node, Traversal.full_key(node, root), root, &visitor) }
        self
      end

      # `node.full_key(root: root)`. Interpolated, so that a key that was a Symbol or an Integer gives a UTF-8 String.
      # @api private
      def self.full_key(node, root)
        (node.parent? && (root || node.parent.parent?)) ? "#{full_key(node.parent, root)}.#{node.key}" : "#{node.key}" # rubocop:disable Style/RedundantInterpolation
      end

      # @api private
      def self.each_leaf_key(node, key, root, &visitor)
        if node.leaf?
          visitor.yield(key, node)
        elsif node.children?
          node.children.each do |child|
            each_leaf_key(child, (root || node.parent?) ? "#{key}.#{child.key}" : child.key.to_s.dup, root, &visitor)
          end
        end
      end

      # Every leaf with its {KeyPath}: `prefix` followed by the keys of the leaf's ancestors in this tree and its own.
      # Unlike {#keys}, a blank segment (`nested.""`) or a dot in a segment (`"a.b"`) is kept as it is, so the path
      # finds the same node in another tree with `Siblings#dig(*path)`.
      # The paths are built while walking down, one for each node, and are not kept on the nodes.
      # @param prefix [KeyPath] e.g. empty for a key tree, or `KeyPath["en"]` for the children of an `en` root.
      # @yieldparam path [KeyPath]
      # @yieldparam node [Node] the leaf
      def key_paths(prefix: ::I18n::Tasks::KeyPath::EMPTY, &visitor)
        return to_enum(:key_paths, prefix: prefix) unless visitor

        each { |node| Traversal.each_leaf_path(node, prefix.child(node.key), &visitor) }
        self
      end

      # @api private
      def self.each_leaf_path(node, path, &visitor)
        if node.leaf?
          visitor.yield(path, node)
        elsif node.children?
          node.children.each { |child| each_leaf_path(child, path.child(child.key), &visitor) }
        end
      end

      # Like {#select_keys}, with the keys as in {#key_paths}.
      # @return [Siblings] a new tree with copies of the leaves for which the block returns true, and their ancestors.
      def select_key_paths(prefix: ::I18n::Tasks::KeyPath::EMPTY, &block)
        matches = nodes_by_key_path_filter(prefix, &block)
        select_nodes { |node| matches.include?(node) }
      end

      # Like {#select_keys!}, with the keys as in {#key_paths}.
      # @return [self]
      def select_key_paths!(prefix: ::I18n::Tasks::KeyPath::EMPTY, &block)
        matches = nodes_by_key_path_filter(prefix, &block)
        select_nodes! { |node| matches.include?(node) }
      end

      # @return [Set<Node>] the leaves for which the block returns true, and their ancestors.
      def nodes_by_key_path_filter(prefix, &block)
        matches = Set.new.compare_by_identity
        key_paths(prefix: prefix) do |path, node|
          Traversal.add_with_ancestors(matches, node) if block.yield(path, node)
        end
        matches
      end

      # @param nodes [Enumerable<Node>] nodes of this tree, e.g. some of its leaves
      # @return [Siblings] a new tree with copies of `nodes` and their ancestors, without walking the rest of the tree
      def select_with_ancestors(nodes)
        selected = Set.new.compare_by_identity
        nodes.each { |node| Traversal.add_with_ancestors(selected, node) }
        select_nodes { |node| selected.include?(node) }
      end

      # Adds `node` and its ancestors to `set`, stopping at the first one already in it.
      # @api private
      def self.add_with_ancestors(set, node)
        node.walk_to_root { |ancestor| break unless set.add?(ancestor) }
      end

      def key_names(root: false)
        keys(root: root).map { |key, _node| key }
      end

      def key_values(root: false)
        keys(root: root).map { |key, node| [key, node.value] }
      end

      def root_key_values(sort = false)
        result = keys(root: false).map { |key, node| [node.root.key, key, node.value] }
        result.sort! { |a, b| (a[0] == b[0]) ? a[1] <=> b[1] : a[0] <=> b[0] } if sort
        result
      end

      def root_key_value_data(sort = false)
        # `node.data` would create an empty hash on every node without data
        result = keys(root: false).map { |key, node| [node.root.key, key, node.value, node.data? ? node.data : {}] }
        result.sort! { |a, b| (a[0] == b[0]) ? a[1] <=> b[1] : a[0] <=> b[0] } if sort
        result
      end

      #-- modify / derive

      # Select the nodes for which the block returns true. Pre-order traversal.
      # @return [Siblings] a new tree
      def select_nodes(parent: nil, &block)
        tree = Siblings.new(parent: parent)
        each do |node|
          next unless block.yield(node)

          copy = node.derive(parent: parent, children: nil)
          copy.children = node.children.select_nodes(parent: copy, &block) if node.children
          tree.append! copy
        end
        tree
      end

      # Select the nodes for which the block returns true. Pre-order traversal.
      # @return [Siblings] self
      def select_nodes!(&block)
        to_remove = []
        each do |node|
          if block.yield(node)
            node.children&.select_nodes!(&block)
          else
            # removing during each is unsafe
            to_remove << node
          end
        end
        to_remove.each { |node| remove! node }
        self
      end

      # @return [Siblings]
      def select_keys(root: false, &block)
        matches = get_nodes_by_key_filter(root: root, &block)
        select_nodes do |node|
          matches.include?(node)
        end
      end

      # @return [Siblings]
      def select_keys!(root: false, &block)
        matches = get_nodes_by_key_filter(root: root, &block)
        select_nodes! do |node|
          matches.include?(node)
        end
      end

      # @return [Set<I18n::Tasks::Data::Tree::Node>]
      def get_nodes_by_key_filter(root: false, &block)
        matches = Set.new
        keys(root: root) do |full_key, node|
          Traversal.add_with_ancestors(matches, node) if block.yield(full_key, node)
        end
        matches
      end

      # @return [Siblings]
      def intersect_keys(other_tree, key_opts = {}, &block)
        if block
          select_keys(**key_opts.slice(:root)) do |key, node|
            other_node = other_tree[key]
            other_node && yield(key, node, other_node)
          end
        else
          select_keys(**key_opts.slice(:root)) { |key, _node| other_tree[key] }
        end
      end

      def grep_keys(match, opts = {})
        select_keys(**opts) do |full_key, _node|
          match === full_key # rubocop:disable Style/CaseEquality
        end
      end

      def set_each_value!(val_pattern, key_pattern = nil, &value_proc) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity
        # A lone placeholder keeps the value's type, so that an array stays an array
        lone_placeholder = val_pattern&.match(/\A%\{(\w+)\}\z/)&.[](1)&.to_sym
        interpolate = lambda do |values|
          lone_value = values[lone_placeholder] if lone_placeholder
          return lone_value.dup unless lone_value.nil?

          StringInterpolation.interpolate_soft(val_pattern, values)
        end
        value_proc ||= proc do |node|
          node_value = node.value
          next node_value if node.reference?

          kept_value = node_value.is_a?(String) ? node_value.presence : node_value
          human_key = ActiveSupport::Inflector.humanize(node.key.to_s)
          full_key = node.full_key
          default = (node.data[:occurrences] || []).detect { |o| o.default_arg.presence }.try(:default_arg)
          if default.is_a?(Hash)
            default.each_with_object({}) do |(k, v), h|
              h[k] = interpolate.call(
                value: node_value,
                human_key: human_key,
                key: full_key,
                default: v,
                value_or_human_key: kept_value.nil? ? human_key : kept_value,
                value_or_default_or_human_key: kept_value.nil? ? v || human_key : kept_value
              )
            end
          else
            interpolate.call(
              value: node_value,
              human_key: human_key,
              key: full_key,
              default: default,
              value_or_human_key: kept_value.nil? ? human_key : kept_value,
              value_or_default_or_human_key: kept_value.nil? ? default || human_key : kept_value
            )
          end
        end
        pattern_re = I18n::Tasks::KeyPatternMatching.compile_key_pattern(key_pattern) if key_pattern.present?
        keys.each do |key, node|
          next if pattern_re && key !~ pattern_re

          node.value = value_proc.call(node)
        end
        self
      end
    end
  end
end
