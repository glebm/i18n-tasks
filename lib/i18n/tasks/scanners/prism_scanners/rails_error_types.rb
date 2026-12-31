# frozen_string_literal: true

require "prism"

module I18n::Tasks::Scanners::PrismScanners
  # The error types that Rails adds to a model by itself, e.g. `:blank` for `presence: true`. Rails has a text for each of
  # them, and an app may override it for one model or attribute, or for all of them.
  module RailsErrorTypes
    # All of them: the `errors.messages` in the locale files of Active Model and Active Record.
    ALL = %w[
      accepted blank confirmation empty equal_to even exclusion greater_than greater_than_or_equal_to in
      inclusion invalid less_than less_than_or_equal_to model_invalid not_a_number not_an_integer odd
      other_than password_too_long present record_invalid required restrict_dependent_destroy.has_many
      restrict_dependent_destroy.has_one taken too_long too_short
      wrong_length
    ].to_set.freeze

    # The validators that always add the same type.
    VALIDATORS = {
      "absence" => %w[present],
      "acceptance" => %w[accepted],
      "associated" => %w[invalid],
      "confirmation" => %w[confirmation],
      "exclusion" => %w[exclusion],
      "format" => %w[invalid],
      "inclusion" => %w[inclusion],
      "presence" => %w[blank],
      "uniqueness" => %w[taken]
    }.freeze

    # The type for each option of `length:`.
    LENGTH = {
      "minimum" => %w[too_short],
      "maximum" => %w[too_long],
      "is" => %w[wrong_length],
      "in" => %w[too_short too_long],
      "within" => %w[too_short too_long]
    }.freeze

    # These options of `comparison:` and `numericality:` are also the types.
    COMPARISONS = %w[greater_than greater_than_or_equal_to equal_to less_than less_than_or_equal_to other_than].freeze
    NUMBER_CHECKS = [*COMPARISONS, "in", "odd", "even"].freeze

    class << self
      # @param validator [String] as in `validates :name, presence: true`
      # @param options [Prism::Node, nil] the options of the validator, e.g. `true` or `{minimum: 2}`. nil without any.
      # @param shared [Prism::Node, nil] the options for every validator of the call, e.g. `allow_blank: false`
      # @return [Array<String>] the types that the validator may add: all of them if the options cannot be read, and
      #   none for a custom validator.
      def for_validator(validator, options, shared = nil)
        case validator
        when "length" then length_types(options, shared)
        when "comparison" then ["blank", *(option_names(options) || COMPARISONS) & COMPARISONS]
        when "numericality" then numericality_types(option_names(options))
        else VALIDATORS.fetch(validator, [])
        end
      end

      private

      def length_types(options, shared)
        names = option_names(options) || []
        types = LENGTH.values_at(*names).compact.flatten
        return LENGTH.values.flatten.uniq if types.empty?

        # Rails sets `minimum: 1` for it
        types << "too_short" if (allow_blank(options) || allow_blank(shared)).is_a?(Prism::FalseNode)
        types.uniq
      end

      def allow_blank(options)
        return unless options.is_a?(Prism::HashNode) || options.is_a?(Prism::KeywordHashNode)

        names = option_names(options)
        options.elements[names.index("allow_blank")].value if names&.include?("allow_blank")
      end

      def numericality_types(names)
        return ["not_a_number", "not_an_integer", *NUMBER_CHECKS] if names.nil?

        types = ["not_a_number", *names & NUMBER_CHECKS]
        types << "not_an_integer" if names.include?("only_integer")
        types
      end

      # @return [Array<String>, nil] nil if they cannot be read, e.g. `length: LIMITS` or `length: {**limits}`
      def option_names(options)
        case options
        when nil, Prism::TrueNode then []
        # `length: 2..5` is short for `length: {in: 2..5}`
        when Prism::RangeNode then ["in"]
        when Prism::HashNode, Prism::KeywordHashNode
          names = options.elements.map { |element| element.key.unescaped if element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) }
          names unless names.include?(nil)
        end
      end
    end
  end
end
