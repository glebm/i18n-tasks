# frozen_string_literal: true

require "i18n/tasks/date_time_formats"
require_relative "translation_method"

module I18n::Tasks::Scanners::Extensions
  # Finds the formats of dates and times: `l(date, format: :short)`, `localize`, and Rails' `time_tag`, without a
  # receiver or on `I18n`. The Prism scanner always runs it, after the extensions in `search.extensions`.
  class LocalizeMethod < TranslationMethod
    def messages
      %i[l localize time_tag]
    end

    def match(call, _context = nil)
      return unless receiver?(call.receiver) && call.argument(0)

      format = read_format(call.argument(:format)&.prism_node)
      return if format.nil? || format.empty?

      keys = I18n::Tasks::DateTimeFormats.keys(format)
      Match.new(
        key: keys.first,
        raw_key: format,
        candidate_keys: keys.drop(1),
        candidate_chains: keys.map { |key| [key] },
        plural: false
      )
    end

    private

    # Only Symbols are keys: a String is the format itself, e.g. "%d %b".
    # With `search.strict: false`, any other value is read as its source, `\#{format}`, as it may be any format.
    # @param node [Prism::Node, nil]
    # @return [String, nil]
    def read_format(node)
      case node
      when nil, Prism::NilNode, Prism::StringNode, Prism::InterpolatedStringNode then nil
      when Prism::SymbolNode then node.unescaped
      else
        return if strict?

        arguments = I18n::Tasks::Scanners::PrismScanners::Arguments
        node.is_a?(Prism::InterpolatedSymbolNode) ? arguments.interpolated(node, strict: false) : arguments.source(node)
      end
    end
  end
end
