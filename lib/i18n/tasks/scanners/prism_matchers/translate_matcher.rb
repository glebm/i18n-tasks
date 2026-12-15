# frozen_string_literal: true

require "i18n/tasks/scanners/prism_matchers/base_matcher"

module I18n::Tasks::Scanners::PrismMatchers
  # Finds translation calls: `t`, `t!`, `translate` and `translate!`, without a receiver or on `I18n`.
  #
  # The Prism scanner always runs this matcher first. Subclass it for your own translation methods, and list the
  # subclass in `search.ast_matchers`:
  #
  #   class ItMatcher < I18n::Tasks::Scanners::PrismMatchers::TranslateMatcher
  #     def messages = %i[it]
  #     def receivers = [nil, "It"]
  #   end
  #
  # Calls without a receiver resolve relative keys (`it(".title")`) like `t`; calls on a receiver do not.
  class TranslateMatcher < BaseMatcher
    def messages
      %i[t t! translate translate!]
    end

    # @return [Array<String, nil>] the receivers: constant names, or nil for a call without a receiver.
    #   A name matches with or without a leading "::", e.g. "I18n" matches both `I18n.t` and `::I18n.t`.
    def receivers
      [nil, "I18n"]
    end

    def match(node)
      return unless receiver?(node.receiver)

      args, keywords = arguments(node)
      key = args.first
      return unless key.is_a?(String)

      # Only calls without a receiver have relative keys: `I18n.t(".key")` is the key "key".
      return translation(key, options: keywords) unless node.receiver && key.start_with?(".")

      translation(key.delete_prefix("."), options: keywords).tap { |match| match.raw_key = key }
    end

    private

    def receiver?(node)
      return receiver_names.include?(nil) if node.nil?

      name = constant_name(node)
      !name.nil? && receiver_names.include?(name.delete_prefix("::"))
    end

    def receiver_names
      @receiver_names ||= read_receivers.map do |receiver|
        unless receiver.nil? || receiver.is_a?(String) || receiver.is_a?(Symbol)
          fail ArgumentError, "#{self.class.name}#receivers must be constant names or nil, got #{receiver.inspect}"
        end

        receiver&.to_s&.delete_prefix("::")
      end.freeze
    end

    def read_receivers
      names = receivers
      return names if names.is_a?(Array)

      fail ArgumentError, "#{self.class.name}#receivers must return an Array of constant names or nil, " \
                          "got #{names.inspect}"
    end
  end
end
