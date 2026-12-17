# frozen_string_literal: true

require "i18n/tasks/scanners/prism_matchers/base_matcher"

module I18n::Tasks::Scanners::PrismMatchers
  # The matchers of a scanner, indexed by method name, with their results checked.
  class MatcherSet
    # @param matchers [Array<BaseMatcher>] in the order they are asked.
    # @raise [ArgumentError] if a matcher's #messages is not nil or a list of method names.
    def initialize(matchers)
      @by_message = {}
      @any_call = []
      matchers.each do |matcher|
        messages = read_messages(matcher)
        if messages.nil?
          @any_call << matcher
        else
          messages.each { |message| (@by_message[message] ||= []) << matcher }
        end
      end
      # Those that look at every call are asked after the named ones.
      @by_message.transform_values! { |named| (named + @any_call).freeze }
      @any_call.freeze
    end

    def empty?
      @by_message.empty? && @any_call.empty?
    end

    # Asks the matchers for the method name of the call: first those that list the name in #messages, then those
    # that look at every call, each in the order given.
    #
    # @param node [Prism::CallNode]
    # @param context [Context]
    # @return [Array<Match>, nil] the matches of the first matcher that returned any, or nil.
    # @raise [ArgumentError] if a matcher returns something other than nil, false, a Match or an Array of them.
    def match(node, context)
      @by_message.fetch(node.name, @any_call).each do |matcher|
        matches = check_result(matcher, matcher.match(node, context))
        return matches unless matches.empty?
      end
      nil
    end

    private

    def read_messages(matcher)
      messages = matcher.messages
      return nil if messages.nil?

      valid = messages.is_a?(Array) && messages.all? { |message| message.is_a?(Symbol) || message.is_a?(String) }
      unless valid
        fail ArgumentError, "#{matcher.class.name}#messages must return nil or an Array of method names, " \
                            "got #{messages.inspect}"
      end

      messages.map(&:to_sym)
    end

    def check_result(matcher, result)
      # The common case: one Match, as from TranslateMatcher.
      return [result] if result.is_a?(Match) && result.key.is_a?(String)

      # nil and false are no match, e.g. from `condition && translation(key)`.
      # Not Array(result): a Match is a Struct, which Array() turns into its values.
      matches = (result.is_a?(Array) ? result : [result]).select(&:itself)
      matches.each do |match|
        next if match.is_a?(Match) && match.key.is_a?(String)

        fail ArgumentError, "#{matcher.class.name}#match must return nil, false, a Match or an Array of Matches " \
                            "(built with #translation), got #{result.inspect}"
      end
      matches
    end
  end
end
