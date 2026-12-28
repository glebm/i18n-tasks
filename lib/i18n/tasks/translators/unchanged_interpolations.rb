# frozen_string_literal: true

module I18n::Tasks
  module Translators
    # For AI backends: sends interpolations such as `%{name}` as they are, rather than as `X__0`. The prompt tells the
    # model to keep them, and their names help it to understand the text.
    module UnchangedInterpolations
      protected

      def replace_interpolations(value)
        value
      end

      def restore_interpolations(_untranslated, translated)
        translated
      end
    end
  end
end
