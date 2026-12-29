# frozen_string_literal: true

require "prism"

module I18n::Tasks::Scanners::PrismScanners
  # Comments that say which keys are used, e.g. `# i18n-tasks-use t("a") # why` or `# i18n-tasks-use t("a") t("b")`.
  module MagicComment
    PREFIX = /\A.\s*i18n-tasks-use\s+/
    # Calls after each other on one line are no Ruby until they are separated
    NEXT_CALL = /\s+(?=(?:(?:::)?I18n\.)?t(?:ranslate)?!?[\s(])/

    module_function

    # @param comment [Prism::Comment]
    def match?(comment)
      PREFIX.match?(comment.slice)
    end

    # @param comment [Prism::Comment]
    # @return [Prism::ProgramNode, nil] the calls in the comment, nil if it is no magic comment or cannot be parsed
    def parse(comment)
      return unless match?(comment)

      code = comment.slice.sub(PREFIX, "")
      result = Prism.parse(code)
      result = Prism.parse(code.gsub(NEXT_CALL, "; ")) if result.errors.any?
      result.value if result.errors.empty?
    end
  end
end
