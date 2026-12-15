# frozen_string_literal: true

# The only spec helpers that read the internals of the stored locale trees. The specs in spec/invariants/ use them to
# guard that commands neither change the trees the task has read nor keep derived state on their nodes: such state
# costs too much memory on large apps (see AGENTS.md), and goes stale when a node moves. Other specs test through the
# public API.
module StoredTrees
  # The state a stored tree node holds. Anything else on a node is derived from it.
  NODE_STATE = %i[@key @value @data @parent @warn_about_add_children_to_leaf @children].freeze

  # @return [Hash{String => Data::Tree::Siblings}] the trees the task's data has read so far, by locale
  def stored_locale_trees(task)
    task.data.instance_variable_get(:@trees)
  end

  # Every stored node of the locales, with its identity, path, value, data, state and children. Reads `@data`, so
  # that taking the snapshot creates no data hash.
  def stored_nodes_snapshot(task, locales = task.locales)
    locales.to_h do |locale|
      [locale, task.data[locale].nodes.map do |node|
        [node.object_id, node.walk_to_root.map(&:key).reverse, node.value.dup, node.instance_variable_get(:@data).dup,
          node.instance_variables.sort, node.children&.map(&:object_id)]
      end]
    end
  end
end

RSpec::Matchers.define :keep_nothing_derived do
  match { |node| (node.instance_variables - StoredTrees::NODE_STATE).empty? }
  failure_message do |node|
    "expected #{node.key.inspect} to keep nothing but #{StoredTrees::NODE_STATE.join(", ")}, " \
      "but it has #{(node.instance_variables - StoredTrees::NODE_STATE).join(", ")}"
  end
end
