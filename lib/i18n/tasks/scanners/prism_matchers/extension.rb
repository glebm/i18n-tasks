# frozen_string_literal: true

require "prism"

module I18n::Tasks::Scanners
  # Matchers of the Prism scanner.
  module PrismMatchers
    # A key used by a call found by a matcher.
    #
    # @!attribute key [String] the key. A key starting with "." is relative and resolved like the key of `t(".key")`
    #   at the same place.
    # @!attribute options [Hash{String => Object}] translation options; "scope" is applied to the key.
    # @!attribute candidate_keys [Array<String>] other keys that the call may use, e.g. `attributes.name` for
    #   `User.human_attribute_name(:name)`.
    # @!attribute raw_key [String, nil] the key as written in the source, if it differs from key. Used to highlight
    #   the key in reports.
    Match = Struct.new(:key, :options, :candidate_keys, :raw_key, :default_arg, keyword_init: true)

    # Base class for the Prism scanner's matchers, such as {TranslateMatcher}. A matcher implements {#match} (and
    # usually {#messages}): it finds the keys used by method calls.
    class Extension
      attr_reader :scanner

      # @param scanner [I18n::Tasks::Scanners::RubyScanner, nil]
      def initialize(scanner:)
        @scanner = scanner
      end

      # @return [Array<Symbol>, nil] the method names {#match} looks at, or nil for every call.
      #   Read once, when the scanner is set up.
      def messages
        nil
      end

      # For each method call, the scanner asks the matchers whose {#messages} include the method name. The first one
      # whose {#match} returns a {Match} claims the call. The Rails rules (`human_attribute_name`, `model_name.human`,
      # `before_action`, `mail`) handle the calls that no matcher claims.
      #
      # @param node [Prism::CallNode]
      # @param context [nil] reserved for where the call is.
      # @return [nil, false, Match, Array<Match>] nil or false when the matcher does not handle the call.
      def match(node, context)
        nil
      end

      protected

      # @return [Boolean] whether `search.strict` is not false. True without a scanner.
      def strict?
        scanner.nil? || scanner.config[:strict] != false
      end

      # @param node [Prism::Node, nil]
      # @return [String, nil] the name of a static constant, e.g. "Foo::Bar" or "::I18n", or nil for anything else.
      def constant_name(node)
        case node
        when Prism::ConstantReadNode
          node.name.to_s
        when Prism::ConstantPathNode
          return "::#{node.name}" if node.parent.nil?

          parent = constant_name(node.parent)
          "#{parent}::#{node.name}" if parent
        end
      end
    end
  end
end
