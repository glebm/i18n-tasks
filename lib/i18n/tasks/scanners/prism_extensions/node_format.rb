# frozen_string_literal: true

require_relative "../extensions/extension"

module I18n::Tasks::Scanners
  # The extension format of i18n-tasks 1.3, whose #match gets a Prism::CallNode.
  #
  # @deprecated Will be removed in i18n-tasks 2.0. Use the class of the same name in {Extensions}, whose #match gets an
  #   {Extensions::Call}. See skills/i18n-tasks-prism-extension/references/prism-extensions.md.
  module PrismExtensions
    Match = Extensions::Match
    Context = Extensions::Context

    # Marks the extensions whose #match gets a Prism::CallNode, and gives them the helpers that read one.
    module NodeFormat
      protected

      # @param node [Prism::CallNode]
      # @return [[Array, Hash]] the positional and keyword arguments, as {Extensions::Call#arguments} and
      #   {Extensions::Call#keywords} read them.
      def arguments(node, strict: true)
        args, keywords = PrismScanners::Arguments.read(node, strict:)
        [args.map { |value| PrismScanners::Arguments.static(value) },
          keywords.transform_values { |value| PrismScanners::Arguments.static(value) }]
      end

      # @param node [Prism::Node, nil]
      # @return [String, nil] as {Extensions::Expression#constant_name}
      def constant_name(node)
        Extensions::Expression.wrap(node)&.constant_name
      end
    end
  end
end
