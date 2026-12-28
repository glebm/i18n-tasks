# frozen_string_literal: true

require "prism"
require_relative "../prism_scanners/arguments"

module I18n::Tasks::Scanners
  module Extensions
    # A method call in the scanned code, as {Extension#match} gets it. It does not expose the parser's own objects, so
    # an extension keeps working when i18n-tasks changes its parser.
    class Call
      # @api private
      # @return [Prism::CallNode] may change or go away in any release.
      attr_reader :prism_node

      # @api private
      def initialize(prism_node)
        @prism_node = prism_node
      end

      # @return [Symbol] the name of the method, e.g. :page_title.
      def name
        @prism_node.name
      end

      # @return [Expression, nil] what the method is called on, or nil for a call without a receiver.
      def receiver
        Expression.wrap(@prism_node.receiver)
      end

      # @param strict [Boolean] if false, an interpolated String or Symbol is read as its source, e.g. "a.#{x}", as `t`
      #   calls are with `search.strict: false`.
      # @return [Array] the positional arguments, read like those of `t` calls: literals as Ruby values (Symbols as
      #   Strings), and what cannot be read statically (variables, constants, method calls, interpolations) as nil, in
      #   its place.
      def arguments(strict: true)
        positional, = PrismScanners::Arguments.read(@prism_node, strict:)
        positional.map { |value| PrismScanners::Arguments.static(value) }
      end

      # @param strict [Boolean] as for {#arguments}
      # @return [Hash{String => Object}] the keyword arguments, with values read like {#arguments}. Those whose name
      #   cannot be read statically, e.g. from `**options`, are left out.
      def keywords(strict: true)
        _, keywords = PrismScanners::Arguments.read(@prism_node, strict:)
        keywords.each_with_object({}) do |(name, value), result|
          result[name] = PrismScanners::Arguments.static(value) if name.is_a?(String)
        end
      end

      # @return [Boolean] whether the call may pass arguments that {#arguments} and {#keywords} do not show: `*args`,
      #   `**options`, `...`, or a keyword whose name cannot be read.
      def unknown_arguments?
        (@prism_node.arguments&.arguments || []).any? do |argument|
          case argument
          when Prism::SplatNode, Prism::ForwardingArgumentsNode then true
          when Prism::KeywordHashNode then argument.elements.any? { |element| !named?(element) }
          end
        end
      end

      # An argument that {#arguments} and {#keywords} do not give in full, e.g. the constant in `enum_label(User, :role)`.
      #
      # @param position [Integer, Symbol, String] the position in {#arguments}, or the name of a keyword argument.
      # @return [Expression, nil] nil if the call has no such argument.
      def argument(position)
        arguments = @prism_node.arguments&.arguments || []
        keywords, positional = arguments.partition { |argument| argument.is_a?(Prism::KeywordHashNode) }
        return Expression.wrap(positional[position]) if position.is_a?(Integer)

        name = position.to_s
        element = keywords.first&.elements&.reverse&.find do |candidate|
          candidate.is_a?(Prism::AssocNode) && PrismScanners::Arguments.key_name(candidate.key) == name
        end
        Expression.wrap(element&.value)
      end

      private

      # The keywords that {#keywords} gives.
      def named?(element)
        element.is_a?(Prism::AssocNode) && PrismScanners::Arguments.value(element.key).is_a?(String)
      end
    end

    # A piece of code in a {Call}: its receiver or an argument.
    class Expression
      # @api private
      # @return [Expression, nil]
      def self.wrap(prism_node)
        # Shorthand keyword arguments, e.g. `model:` for `model: model`.
        prism_node = prism_node.value if prism_node.is_a?(Prism::ImplicitNode)
        new(prism_node) if prism_node
      end

      # @api private
      # @return [Prism::Node] may change or go away in any release.
      attr_reader :prism_node

      # @api private
      def initialize(prism_node)
        @prism_node = prism_node
      end

      # @return [String, nil] the name of a static constant as written, e.g. "Foo::Bar" or "::I18n", or nil for
      #   anything else.
      def constant_name
        read_constant_name(@prism_node)
      end

      # The value of a literal, as Ruby has it. Unlike in {Call#arguments}, a Symbol stays a Symbol, so `title(:saved)`
      # can be told from `title("Saved!")`, and true, false, Floats and Hashes are read too.
      #
      # @return [String, Symbol, Integer, Float, true, false, Array, Hash, nil] nil for `nil` and for what cannot be read
      #   statically, also inside an Array or a Hash. Hash entries whose key cannot be read, and `**options`, are left out.
      def value
        read_value(@prism_node)
      end

      # @return [Boolean] whether this is `self`.
      def self?
        @prism_node.is_a?(Prism::SelfNode)
      end

      # @return [Call, nil] the method call, e.g. `User.model_name` as the receiver in `User.model_name.human`, or nil
      #   for anything else.
      def call
        Call.new(@prism_node) if @prism_node.is_a?(Prism::CallNode)
      end

      private

      def read_value(node)
        case node
        when Prism::StringNode, Prism::InterpolatedStringNode then PrismScanners::Arguments.literal_text(node)
        when Prism::SymbolNode then node.unescaped.to_sym
        when Prism::IntegerNode, Prism::FloatNode then node.value
        when Prism::TrueNode then true
        when Prism::FalseNode then false
        when Prism::ArrayNode then node.elements.map { |element| read_value(element) }
        when Prism::HashNode then read_hash(node)
        end
      end

      def read_hash(node)
        node.elements.each_with_object({}) do |element, hash|
          next unless element.is_a?(Prism::AssocNode)

          key = read_value(element.key)
          hash[key] = read_value(element.value) unless key.nil?
        end
      end

      def read_constant_name(node)
        case node
        when Prism::ConstantReadNode
          node.name.to_s
        when Prism::ConstantPathNode
          return "::#{node.name}" if node.parent.nil?

          parent = read_constant_name(node.parent)
          "#{parent}::#{node.name}" if parent
        end
      end
    end
  end
end
