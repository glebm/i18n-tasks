# frozen_string_literal: true

require "i18n/tasks/scanners/prism_matchers/extension"

module I18n::Tasks::Scanners
  module PrismMatchers
    # Base class for Prism matchers: extensions that implement {#match}. See {Extension} and
    # doc/prism-extensions.md.
    class BaseMatcher < Extension
      # @param node [Prism::CallNode]
      # @param context [Context]
      # @return [nil, false, Match, Array<Match>] nil or false when the matcher does not handle the call.
      def match(node, context)
        fail NotImplementedError, "#{self.class.name}#match"
      end
    end
  end
end
