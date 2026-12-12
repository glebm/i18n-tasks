# frozen_string_literal: true

module I18n::Tasks::Scanners
  # Reads the `receiver_messages` scanner option, a list of `[receiver, message]` pairs naming the calls that are
  # translation calls, e.g. `[[nil, :t], ["I18n", :t], ["::I18n", :t]]`.
  #
  # A receiver is written as:
  # * `nil` for a call without a receiver, e.g. `t(".key")`.
  # * a constant name as a String or Symbol, e.g. `"I18n"`, `"::I18n"`, `"Foo::Bar"`. A name matches the receiver
  #   as written: `"I18n"` does not match `::I18n`.
  # * (deprecated) a whitequark/parser constant node, e.g. `AST::Node.new(:const, [nil, :I18n])`.
  module ReceiverMessages
    DEFAULT_MESSAGES = %i[t t! translate translate!].freeze
    DEFAULT_RECEIVERS = [nil, "I18n", "::I18n"].freeze
    DEFAULT = DEFAULT_MESSAGES.product(DEFAULT_RECEIVERS).map(&:reverse).freeze

    CONSTANT_NAME = /\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/

    # Returned by {.prism_receiver_name} for a receiver that no `receiver_messages` entry can match.
    UNSUPPORTED = Object.new.freeze

    module_function

    # @param receiver [nil, String, Symbol, AST::Node]
    # @return [nil, String] nil for no receiver, otherwise the constant name, e.g. "::I18n".
    # @raise [ArgumentError] if the receiver is not a constant.
    def normalize_receiver(receiver)
      case receiver
      when nil
        nil
      when String, Symbol
        name = receiver.to_s.strip
        fail ArgumentError, "not a constant name: #{receiver.inspect}" unless CONSTANT_NAME.match?(name)

        name
      else
        # The whitequark/parser `ast` gem may not be loaded.
        fail ArgumentError, "unsupported receiver: #{receiver.inspect}" unless ast_node?(receiver)

        ast_constant_name(receiver) ||
          fail(ArgumentError, "only constant receivers are supported, got: #{receiver.inspect}")
      end
    end

    # @return [Symbol]
    def normalize_message(message)
      fail ArgumentError, "missing message" if message.nil? || message.to_s.empty?

      message.to_sym
    end

    # @return [Hash{Symbol => Set<nil, String>}] receiver names by message.
    def to_lookup(pairs)
      pairs.each_with_object({}) do |(receiver, message), lookup|
        (lookup[message] ||= Set.new) << receiver
      end
    end

    def ast_node?(value)
      defined?(::AST::Node) && value.is_a?(::AST::Node)
    end

    # @param name [nil, String] a normalized receiver.
    # @return [nil, AST::Node] the whitequark/parser node for the receiver.
    def to_ast_node(name)
      return if name.nil?

      root = name.start_with?("::") ? ::AST::Node.new(:cbase) : nil
      name.delete_prefix("::").split("::").inject(root) do |scope, part|
        ::AST::Node.new(:const, [scope, part.to_sym])
      end
    end

    # @param node [AST::Node]
    # @return [nil, String]
    def ast_constant_name(node)
      return unless node.type == :const

      scope, name = node.children
      case scope&.type
      when nil then name.to_s
      when :cbase then "::#{name}"
      when :const
        parent = ast_constant_name(scope)
        "#{parent}::#{name}" if parent
      end
    end

    # @param node [nil, Prism::Node] the receiver of a call.
    # @return [nil, String, UNSUPPORTED] nil for no receiver, the constant name, or UNSUPPORTED.
    def prism_receiver_name(node)
      return if node.nil?

      prism_constant_name(node) || UNSUPPORTED
    end

    # @return [nil, String] e.g. "Foo::Bar" or "::I18n", nil for anything but a static constant.
    def prism_constant_name(node)
      case node
      when Prism::ConstantReadNode
        node.name.to_s
      when Prism::ConstantPathNode
        return "::#{node.name}" if node.parent.nil?

        parent = prism_constant_name(node.parent)
        "#{parent}::#{node.name}" if parent
      end
    end
  end
end
