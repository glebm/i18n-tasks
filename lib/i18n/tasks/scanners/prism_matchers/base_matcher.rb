# frozen_string_literal: true

require "prism"
require "i18n/tasks/scanners/receiver_messages"
require "i18n/tasks/scanners/prism_scanners/arguments"

module I18n::Tasks::Scanners
  # Matchers that extend the Prism scanner. See doc/prism-extensions.md.
  module PrismMatchers
    # A key used by a call found by a matcher.
    #
    # @!attribute key [String] the key. A key starting with "." is relative and resolved like the key of `t(".key")`
    #   at the same place.
    # @!attribute options [Hash{String => Object}] translation options; "scope" is applied to the key.
    # @!attribute candidate_keys [Array<String>] other keys that the call may use, e.g. `attributes.name` for
    #   `User.human_attribute_name(:name)`.
    Match = Struct.new(:key, :options, :candidate_keys, keyword_init: true)

    # Base class for Prism matchers, listed in `search.ast_matchers`.
    #
    # The scanner calls {#match} for each call that is not a translation call (`receiver_messages`) and that the
    # built-in Rails rules do not handle, and whose name is one of {#messages}.
    class BaseMatcher
      attr_reader :scanner

      # @param scanner [I18n::Tasks::Scanners::RubyScanner]
      def initialize(scanner:)
        @scanner = scanner
      end

      # @return [Array<Symbol>, nil] the method names this matcher looks at, or nil for every call.
      def messages
        nil
      end

      # @param node [Prism::CallNode]
      # @return [nil, Match, Array<Match>]
      def match(node)
        fail NotImplementedError, "#{self.class.name}#match"
      end

      protected

      # @return [[Array, Hash]] the positional and keyword arguments of the call, read like those of `t` calls:
      #   literals as Ruby values (Symbols as Strings), keyword names as Strings, and values that cannot be read
      #   statically (variables, method calls, interpolations) as nil, in their place.
      def arguments(node)
        args, keywords = PrismScanners::Arguments.read(node)
        [args.map { |value| static_value(value) }, keywords.transform_values { |value| static_value(value) }]
      end

      # @return [String, nil] the value of a String, Symbol or Integer literal, or nil.
      def literal_string(value)
        case value
        when String then value
        when Symbol, Integer then value.to_s
        end
      end

      # @return [String, nil] the name of a static constant, e.g. "Foo::Bar" or "::I18n".
      def constant_name(node)
        ReceiverMessages.prism_constant_name(node)
      end

      # @return [Match]
      def translation(key, options: {}, candidate_keys: [])
        Match.new(key: key, options: options.transform_keys(&:to_s), candidate_keys: Array(candidate_keys))
      end

      private

      def static_value(value)
        return nil if PrismScanners::Arguments.dynamic?(value)

        value.is_a?(Array) ? value.map { |element| static_value(element) } : value
      end
    end
  end
end
