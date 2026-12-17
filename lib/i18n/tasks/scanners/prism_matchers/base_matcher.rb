# frozen_string_literal: true

require "prism"
require "i18n/tasks/scanners/prism_scanners/arguments"
require "i18n/tasks/scanners/prism_matchers/context"

module I18n::Tasks::Scanners
  # Matchers that extend the Prism scanner. See doc/prism-extensions.md.
  module PrismMatchers
    # A key used by a call found by a matcher. Build it with {BaseMatcher#translation}.
    #
    # @!attribute key [String] the key. A key starting with "." is relative and resolved like the key of `t(".key")`
    #   at the same place.
    # @!attribute options [Hash{String => Object}] translation options; "scope" is applied to the key.
    # @!attribute candidate_keys [Array<String>] other keys that the call may use, e.g. `attributes.name` for
    #   `User.human_attribute_name(:name)`.
    # @!attribute raw_key [String, nil] the key as written in the source, if it differs from key. Used to highlight
    #   the key in reports.
    Match = Struct.new(:key, :options, :candidate_keys, :raw_key, :default_arg, keyword_init: true)

    # Base class for Prism matchers, listed in `search.ast_matchers`.
    #
    # For each method call, the scanner asks the matchers whose {#messages} include the method name. The first one
    # whose {#match} returns a {Match} claims the call. Matchers from the config run after the built-in translation
    # calls (`t`) and before the Rails rules (`human_attribute_name`, `model_name.human`, `before_action`, `mail`),
    # so they can replace a Rails rule. See doc/prism-extensions.md.
    class BaseMatcher
      attr_reader :scanner

      # @param scanner [I18n::Tasks::Scanners::RubyScanner, nil]
      def initialize(scanner:)
        @scanner = scanner
      end

      # @return [Array<Symbol>, nil] the method names this matcher looks at, or nil for every call.
      #   Read once, when the scanner is set up.
      def messages
        nil
      end

      # @param node [Prism::CallNode]
      # @param context [Context] the file, class and method around the call, and model lookups. Do not keep it:
      #   the scanner reuses it for the next call.
      # @return [nil, false, Match, Array<Match>] nil or false when the matcher does not handle the call.
      def match(node, context)
        fail NotImplementedError, "#{self.class.name}#match"
      end

      protected

      # @return [[Array, Hash]] the positional and keyword arguments of the call, read like those of `t` calls:
      #   literals as Ruby values (Symbols as Strings), keyword names as Strings, and values that cannot be read
      #   statically (variables, method calls, interpolations) as nil, in their place.
      #
      #   With `strict: false`, an interpolated String or Symbol is read as its source, e.g. "a.#{x}", as `t` calls
      #   are with `search.strict: false`.
      def arguments(node, strict: true)
        args, keywords = PrismScanners::Arguments.read(node, strict:)
        [args.map { |value| static_value(value) }, keywords.transform_values { |value| static_value(value) }]
      end

      # @return [Boolean] whether `search.strict` is not false. True without a scanner.
      def strict?
        scanner.nil? || scanner.config[:strict] != false
      end

      # @return [String, nil] the value of a String, Symbol or Integer literal, or nil.
      def literal_string(value)
        case value
        when String then value
        when Symbol, Integer then value.to_s
        end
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

      # @param key [String, Symbol] the key; a key starting with "." is relative.
      # @param options [Hash] translation options; "scope" (or :scope) is applied to the key.
      # @param candidate_keys [String, Array<String>] other keys the call may use. Not supported for relative keys.
      # @return [Match]
      # @raise [ArgumentError] for a key that is not a String or Symbol, or candidate keys of a relative key.
      def translation(key, options: {}, candidate_keys: [])
        unless key.is_a?(String) || key.is_a?(Symbol)
          fail ArgumentError, "#{self.class.name}: the key must be a String or Symbol, got #{key.inspect}"
        end

        key = key.to_s
        candidate_keys = Array(candidate_keys).map(&:to_s)
        if key.start_with?(".") && candidate_keys.any?
          fail ArgumentError, "#{self.class.name}: candidate keys are not supported for the relative key #{key.inspect}"
        end

        Match.new(key: key, options: options.transform_keys(&:to_s), candidate_keys: candidate_keys)
      end

      private

      def static_value(value)
        return nil if PrismScanners::Arguments.dynamic?(value)

        value.is_a?(Array) ? value.map { |element| static_value(element) } : value
      end
    end
  end
end
