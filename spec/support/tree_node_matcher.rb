# frozen_string_literal: true

# A stored tree node holds its own state only: a value derived from it, such as its full key, kept on every node
# costs too much memory on large apps (see AGENTS.md), and goes stale when the node moves.
NODE_STATE = %i[@key @value @data @parent @warn_about_add_children_to_leaf @children].freeze

RSpec::Matchers.define :keep_nothing_derived do
  match { |node| (node.instance_variables - NODE_STATE).empty? }
  failure_message do |node|
    "expected #{node.key.inspect} to keep nothing but #{NODE_STATE.join(", ")}, " \
      "but it has #{(node.instance_variables - NODE_STATE).join(", ")}"
  end
end
