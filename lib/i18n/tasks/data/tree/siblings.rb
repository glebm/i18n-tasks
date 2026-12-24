# frozen_string_literal: true

require "set"
require "i18n/tasks/split_key"
require "i18n/tasks/data/tree/nodes"

module I18n::Tasks::Data::Tree
  # Siblings represents a subtree sharing a common parent
  # in case of an empty parent (nil) it represents a forest
  # siblings' keys are unique
  class Siblings < Nodes # rubocop:disable Metrics/ClassLength
    include ::I18n::Tasks::SplitKey
    include ::I18n::Tasks::PluralKeys

    attr_reader :parent, :key_to_node

    def initialize(opts = {})
      super(nodes: opts[:nodes])
      @parent = opts[:parent] || first.try(:parent)
      @list.map! { |node| (node.parent == @parent) ? node : node.derive(parent: @parent) }
      @key_to_node = @list.each_with_object({}) { |node, h| h[node.key] = node }
      @warn_about_add_children_to_leaf = opts.fetch(:warn_about_add_children_to_leaf, true)
    end

    def attributes
      super.merge(parent: @parent)
    end

    def rename_key(key, new_key)
      node = key_to_node.delete(key)
      replace_node! node, node.derive(key: new_key)
      self
    end

    # @param from_pattern [Regexp]
    # @param to_pattern [Regexp]
    # @param root [Boolean]
    # @return {old key => new key}
    def mv_key!(from_pattern, to_pattern, root: false, retain: false) # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
      moved_forest = Siblings.new
      moved_nodes = Set.new.compare_by_identity
      old_key_to_new_key = {}
      nodes do |node|
        full_key = node.full_key(root: root)
        if from_pattern =~ full_key
          moved_nodes << node
          if to_pattern.empty?
            old_key_to_new_key[full_key] = nil
            next
          end
          match = $~
          new_key = to_pattern.gsub(/\\\d+/) { |m| match[m[1..].to_i] }
          old_key_to_new_key[full_key] = new_key
          moved_forest.merge!(Siblings.new.tap do |forest|
            forest[[(node.root.try(:key) unless root), new_key].compact.join(".")] =
              node.derive(key: split_key(new_key).last)
          end)
        end
      end
      # Adjust references
      # TODO: support nested references better
      nodes do |node|
        next unless node.reference?

        old_target = [(node.root.key if root), node.value.to_s].compact.join(".")
        new_target = old_key_to_new_key[old_target]
        if new_target
          new_target = new_target.sub(/\A[^.]*\./, "") if root
          node.value = new_target.to_sym
        end
      end
      remove_nodes_and_emptied_ancestors!(moved_nodes) unless retain
      merge! moved_forest
      old_key_to_new_key
    end

    def replace_node!(node, new_node)
      @list[@list.index(node)] = new_node
      key_to_node[new_node.key] = new_node
    end

    # @return [Node] by full key
    def get(full_key)
      dig(*split_key(full_key.to_s))
    end

    # @return [Node] by key parts, which may be blank or contain a dot
    def dig(first_key, *rest)
      node = key_to_node[first_key]
      rest.each do |key|
        return nil unless node&.children

        node = node.children.key_to_node[key]
      end
      node
    end

    alias_method :[], :get

    # add or replace node by full key
    def set(full_key, node)
      fail "value should be a I18n::Tasks::Data::Tree::Node" unless node.is_a?(Node)

      key_part, rest = split_key(full_key, 2)
      child = key_to_node[key_part]

      if rest
        unless child
          child = Node.new(
            key: key_part,
            parent: parent,
            children: [],
            warn_about_add_children_to_leaf: @warn_about_add_children_to_leaf
          )
          append! child
        end
        unless child.children
          conditionally_warn_add_children_to_leaf(child, [])
          child.children = []
        end
        child.children.set rest, node
      else
        remove! child if child
        append! node
      end
      node
    end

    alias_method :[]=, :set

    # methods below change state

    def remove!(node)
      super
      key_to_node.delete(node.key)
      self
    end

    def append!(nodes)
      nodes = nodes.map do |node|
        fail "already has a child with key '#{node.key}'" if key_to_node.key?(node.key)

        key_to_node[node.key] = ((node.parent == parent) ? node : node.derive(parent: parent))
      end
      super
      self
    end

    def append(nodes)
      derive.append!(nodes)
    end

    # Makes `new_parent` the parent of these siblings in place, without copying them, unlike `Node#children=` and
    # `Siblings.new`.
    # Only for siblings that nothing else holds, e.g. a key tree that is about to be written.
    # @return [self]
    def adopt!(new_parent)
      @parent = new_parent
      each { |node| node.adopt!(new_parent) }
      self
    end

    # @param on_leaves_merge [Proc] invoked when a leaf is merged with another leaf
    # @param warn_key_prefix [String, nil] prepended to the keys in warnings, e.g. the locale of a key tree
    # @param warn [Boolean] false not to warn when a leaf gets children, e.g. when merging reports rather than data
    # @param adopt [Boolean] take the nodes that are new here as they are instead of copying them. Only for a tree that
    #   nothing else holds, e.g. one just built from a file: it must not be used afterwards.
    def merge!(nodes, on_leaves_merge: nil, warn_key_prefix: nil, warn: true, adopt: false)
      nodes = Siblings.from_nested_hash(nodes) if nodes.is_a?(Hash)
      nodes.each do |node|
        merge_node! node, on_leaves_merge: on_leaves_merge, warn_key_prefix: warn_key_prefix, warn: warn, adopt: adopt
      end
      self
    end

    def merge(nodes)
      derive.merge!(nodes)
    end

    def subtract_keys(keys)
      remove_nodes_and_emptied_ancestors(find_nodes(keys))
    end

    def subtract_keys!(keys)
      remove_nodes_and_emptied_ancestors!(find_nodes(keys))
    end

    # Removes the nodes at the paths of the leaves of `other`, matched segment by segment, so that a blank segment
    # (`en.""`) or a dot in a segment (`"a.b"`) is not taken for its parent or a nested key. A leaf whose path is not
    # found and has no blank segment is looked up by its full key, so that flat dotted keys in `data-remove` input,
    # e.g. `{"en" => {"common.save" => 1}}`, still remove `common: {save: }`.
    def subtract_by_key(other)
      remove_nodes_and_emptied_ancestors(find_nodes_at_paths_of_leaves(other))
    end

    def subtract_by_key!(other)
      remove_nodes_and_emptied_ancestors!(find_nodes_at_paths_of_leaves(other))
    end

    def set_root_key!(new_key, data = nil)
      return self if empty?

      rename_key first.key, new_key
      leaves { |node| node.data.merge! data } if data
      self
    end

    # @param on_leaves_merge [Proc] invoked when a leaf is merged with another leaf
    # @param adopt (see #merge!)
    def merge_node!(node, on_leaves_merge: nil, warn_key_prefix: nil, warn: true, adopt: false) # rubocop:disable Metrics/AbcSize,Metrics/CyclomaticComplexity,Metrics/PerceivedComplexity
      if key_to_node.key?(node.key)
        our = key_to_node[node.key]
        return if our == node

        our.value = node.value if node.leaf?
        our.data.merge!(node.data) if node.data?
        if node.children?
          if our.children
            our.children.merge!(node.children, warn_key_prefix: warn_key_prefix, warn: warn, adopt: adopt)
          else
            conditionally_warn_add_children_to_leaf(our, node.children, warn_key_prefix) if warn
            our.children = node.children
          end
        elsif on_leaves_merge
          on_leaves_merge.call(our, node)
        end
      else
        @list << (key_to_node[node.key] = adopt ? node.adopt!(parent) : node.derive(parent: parent))
      end
    end

    # @param nodes [Enumerable] Modified in-place.
    def remove_nodes_and_emptied_ancestors(nodes)
      add_ancestors_that_only_contain_nodes! nodes
      select_nodes { |node| !nodes.include?(node) }
    end

    # @param nodes [Enumerable] Modified in-place.
    def remove_nodes_and_emptied_ancestors!(nodes)
      add_ancestors_that_only_contain_nodes! nodes
      select_nodes! { |node| !nodes.include?(node) }
    end

    private

    def find_nodes_at_paths_of_leaves(other)
      set = Set.new
      other.leaves do |leaf|
        parts = leaf.walk_to_root.map(&:key).reverse
        node = dig(*parts) || node_at_full_key(parts)
        set << node if node
      end
      set
    end

    # The node at the full key of `parts` split on its dots, nil if a segment would be blank or lost in the split:
    # `get("en.nested.")` is `en.nested`, and `get("en.")` is the whole `en` root.
    def node_at_full_key(parts)
      return if parts.any? { |part| part.nil? || part.empty? }

      full_key = parts.join(".")
      split = split_key(full_key)
      return if split.any?(&:empty?) || split.join(".") != full_key

      get(full_key)
    end

    def find_nodes(keys)
      keys.each_with_object(Set.new) do |key, set|
        node = get(key)
        set << node if node
      end
    end

    # Adds all the ancestors that only contain the given nodes as descendants to the given nodes.
    # @param nodes [Set] Modified in-place.
    def add_ancestors_that_only_contain_nodes!(nodes)
      levels.reverse_each do |level_nodes|
        level_nodes.each { |node| nodes << node if node.children? && node.children.all? { |c| nodes.include?(c) } }
      end
    end

    def conditionally_warn_add_children_to_leaf(node, children, key_prefix = nil)
      return unless @warn_about_add_children_to_leaf
      return if plural_forms?(children)

      warn_add_children_to_leaf(node, key_prefix)
    end

    def warn_add_children_to_leaf(node, key_prefix = nil)
      key = key_prefix ? "#{key_prefix}.#{node.full_key}" : node.full_key
      ::I18n::Tasks::Logging.log_warn "'#{key}' was a leaf, now has children (value <- scope conflict)"
    end

    class << self
      include ::I18n::Tasks::SplitKey

      def null
        new
      end

      def build_forest(opts = {}, &block)
        opts[:nodes] ||= []
        parse_parent_opt!(opts)
        forest = Siblings.new(opts)
        yield(forest) if block
        # forest.parent.children = forest
        forest
      end

      # @param key_occurrences [I18n::Tasks::Scanners::KeyOccurrences]
      # @return [Siblings]
      def from_key_occurrences(key_occurrences)
        build_forest(warn_about_add_children_to_leaf: false) do |forest|
          key_occurrences.each do |key_occurrence|
            # `forest[key] = node` replaces the node at the key: keep the keys under it that came before, for
            # `t("section.title")` before `t("section")`
            forest[key_occurrence.key] = ::I18n::Tasks::Data::Tree::Node.new(
              key: split_key(key_occurrence.key).last,
              data: {occurrences: key_occurrence.occurrences},
              children: forest.get(key_occurrence.key)&.children,
              warn_about_add_children_to_leaf: false
            )
          end
        end
      end

      def from_key_attr(key_attrs, opts = {}, &block)
        build_forest(opts) do |forest|
          key_attrs.each do |(full_key, attr)|
            fail "Invalid key #{full_key.inspect}" if full_key.end_with?(".")

            node = ::I18n::Tasks::Data::Tree::Node.new(**attr, key: split_key(full_key).last)
            yield(full_key, node) if block
            forest[full_key] = node
          end
        end
      end

      # @param paths [Enumerable<KeyPath>] the paths of the leaves, used segment by segment: a segment may be blank
      #   or contain dots.
      # @return [Siblings] a forest with a leaf without a value at each path. When one path is a prefix of
      #   another, the shorter one wins, whatever the order: `en.a` and `en.a.b` give a leaf at `en.a`.
      def from_key_paths(paths, opts = {})
        build_forest(opts) do |forest|
          paths.each do |path|
            siblings = forest
            path.segments.each_with_index do |segment, index|
              node = siblings.key_to_node[segment]
              if index == path.size - 1
                # a shorter path replaces the keys an earlier, longer one added under this node
                if node
                  node.children = nil
                else
                  siblings.append!([::I18n::Tasks::Data::Tree::Node.new(key: segment)])
                end
                break
              end
              # an earlier, shorter path already ends here
              break if node&.leaf?

              node ||= siblings.append!([::I18n::Tasks::Data::Tree::Node.new(key: segment, children: [])])
                .key_to_node[segment]
              siblings = node.children
            end
          end
        end
      end

      def from_key_names(keys, opts = {}, &block)
        build_forest(opts) do |forest|
          keys.each do |full_key|
            node = ::I18n::Tasks::Data::Tree::Node.new(key: split_key(full_key).last)
            yield(full_key, node) if block
            forest[full_key] = node
          end
        end
      end

      # build forest from nested hash, e.g. {'es' => { 'common' => { name => 'Nombre', 'age' => 'Edad' } } }
      # this is the native i18n gem format
      def from_nested_hash(hash, opts = {})
        parse_parent_opt!(opts)
        fail I18n::Tasks::CommandError, "invalid tree #{hash.inspect}" unless hash.respond_to?(:map)

        opts[:nodes] = hash.map { |key, value| Node.from_key_value key, value, parent: opts[:parent] }
        Siblings.new(opts)
      end

      alias_method :[], :from_nested_hash

      # build forest from [[Full Key, Value]]
      def from_flat_pairs(pairs)
        Siblings.new.tap do |siblings|
          pairs.each do |full_key, value|
            siblings[full_key] = ::I18n::Tasks::Data::Tree::Node.new(key: split_key(full_key).last, value: value)
          end
        end
      end

      private

      def parse_parent_opt!(opts)
        opts[:parent] = ::I18n::Tasks::Data::Tree::Node.new(key: opts[:parent_key]) if opts[:parent_key]
        opts[:parent] = ::I18n::Tasks::Data::Tree::Node.new(opts[:parent_attr]) if opts[:parent_attr]
        if opts[:parent_locale]
          opts[:parent] = ::I18n::Tasks::Data::Tree::Node.new(
            key: opts[:parent_locale], data: {locale: opts[:parent_locale]}
          )
        end
      end
    end
  end
end
