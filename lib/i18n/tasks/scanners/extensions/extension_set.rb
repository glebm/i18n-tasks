# frozen_string_literal: true

require_relative "extension"
require_relative "../prism_extensions/node_format"

module I18n::Tasks::Scanners::Extensions
  # The extensions of a scanner that implement #match, indexed by method name, with their results checked.
  class ExtensionSet
    NODE_FORMAT = I18n::Tasks::Scanners::PrismExtensions::NodeFormat
    private_constant :NODE_FORMAT

    # @param extensions [Array<Extension>] in the order they are asked.
    # @raise [ArgumentError] if an extension's #messages is not nil or a list of method names.
    def initialize(extensions)
      @by_message = {}
      @any_call = []
      extensions.each do |extension|
        messages = read_messages(extension)
        if messages.nil?
          @any_call << extension
        else
          messages.each { |message| (@by_message[message] ||= []) << extension }
        end
      end
      # Those that look at every call are asked after the named ones.
      @by_message.transform_values! { |named| (named + @any_call).freeze }
      @any_call.freeze
    end

    # Asks the extensions for the method name of the call: first those that list the name in #messages, then those
    # that look at every call, each in the order given.
    #
    # @param node [Prism::CallNode]
    # @param context [Context]
    # @return [Array<Match>, nil] the matches of the first extension that returned any, or nil.
    # @raise [ArgumentError] if an extension returns something other than nil, false, a Match or an Array of them.
    def match(node, context)
      call = nil
      @by_message.fetch(node.name, @any_call).each do |extension|
        # Extensions in the format of 1.3 get the Prism node.
        argument = extension.is_a?(NODE_FORMAT) ? node : (call ||= Call.new(node))
        matches = check_result(extension, extension.match(argument, context))
        return matches unless matches.empty?
      end
      nil
    end

    private

    def read_messages(extension)
      messages = extension.messages
      return nil if messages.nil?

      valid = messages.is_a?(Array) && messages.all? { |message| message.is_a?(Symbol) || message.is_a?(String) }
      unless valid
        fail ArgumentError, "#{extension.class.name}#messages must return nil or an Array of method names, " \
                            "got #{messages.inspect}"
      end

      messages.map(&:to_sym)
    end

    def check_result(extension, result)
      # The common case: one Match, as from TranslationMethod.
      return [result] if result.is_a?(Match) && result.key.is_a?(String)

      # nil and false are no match, e.g. from `condition && translation(key)`.
      # Not Array(result): a Match is a Struct, which Array() turns into its values.
      matches = (result.is_a?(Array) ? result : [result]).select(&:itself)
      matches.each do |match|
        next if match.is_a?(Match) && match.key.is_a?(String)

        fail ArgumentError, "#{extension.class.name}#match must return nil, false, a Match or an Array of Matches " \
                            "(built with #translation), got #{result.inspect}"
      end
      matches
    end
  end
end
