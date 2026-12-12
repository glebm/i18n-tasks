# frozen_string_literal: true

require_relative "extension"

module I18n::Tasks::Scanners::PrismExtensions
  # Finds translation calls: `t`, `t!`, `translate` and `translate!`, without a receiver or on `I18n`.
  #
  # The Prism scanner always runs this extension first. Subclass it for your own translation methods, and list the
  # subclass in `search.extensions`:
  #
  #   class ItMethod < I18n::Tasks::Scanners::PrismExtensions::TranslationMethod
  #     def messages = %i[it]
  #     def receivers = [nil, "It"]
  #   end
  #
  # Calls without a receiver resolve relative keys (`it(".title")`) like `t`; calls on a receiver do not.
  class TranslationMethod < Extension
    def messages
      %i[t t! translate translate!]
    end

    # @return [Array<String, nil>] the receivers: constant names, or nil for a call without a receiver.
    #   A name matches with or without a leading "::", e.g. "I18n" matches both `I18n.t` and `::I18n.t`.
    def receivers
      [nil, "I18n"]
    end

    def match(node, _context = nil)
      return unless receiver?(node.receiver)

      # With `search.strict: false`, dynamic keys are kept with the source of their dynamic parts.
      # Calls that may pass `count:` also keep the source of any other key or scope, e.g. `t(key, count: n)` as
      # `\#{key}`, so that `missing` still checks the plural forms of the keys they may use.
      # Read without #arguments and #translation, which copy the arguments, as this runs for every translation call.
      # A value that cannot be read stays Arguments::DYNAMIC, which the scope check rejects like nil.
      plural = I18n::Tasks::Scanners::PrismScanners::Arguments.plural(node)
      args, keywords = I18n::Tasks::Scanners::PrismScanners::Arguments.read(
        node, strict: strict?, sources: plural != false
      )
      key = args.first
      return unless key.is_a?(String)

      Match.new(
        # Only calls without a receiver have relative keys: `I18n.t(".key")` is the key "key".
        key: node.receiver ? key.delete_prefix(".") : key,
        raw_key: key,
        options: keywords,
        candidate_keys: NO_CANDIDATE_KEYS,
        # The literal `default:` text, which `add-missing` writes as the value.
        default_arg: I18n::Tasks::Scanners::PrismScanners::Arguments.default_text(node),
        plural:
      )
    end

    NO_CANDIDATE_KEYS = [].freeze
    private_constant :NO_CANDIDATE_KEYS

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
