# frozen_string_literal: true

require_relative "extension"
require_relative "../extensions/translation_method"

module I18n::Tasks::Scanners::PrismExtensions
  # @deprecated Use {Extensions::TranslationMethod}.
  class TranslationMethod < I18n::Tasks::Scanners::Extensions::TranslationMethod
    include NodeFormat

    # @param node [Prism::CallNode]
    def match(node, context = nil)
      super(I18n::Tasks::Scanners::Extensions::Call.new(node), context)
    end
  end
end
