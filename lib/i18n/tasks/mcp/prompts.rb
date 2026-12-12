# frozen_string_literal: true

module I18n::Tasks
  module MCP
    # How to translate, for the server's instructions and the prompts
    TRANSLATION_RULES = <<~TEXT.chomp
      Write a locale at a time, at most about 100 keys a call. Keep interpolation variables such as `%{name}` exactly
      as they are, and keep HTML tags, Markdown and leading or trailing whitespace. Do not translate keys, variable
      names or code. Use `get_translations` for related keys and `find_key_usages` for the code that shows a string,
      so that the words and tone match the rest of the project.
    TEXT

    # Prompts that agents offer as commands, e.g. `/mcp__i18n-tasks__translate_missing` in Claude Code.
    class Prompts
      DEFINITIONS = [
        {
          name: "translate_missing",
          title: "Translate missing keys",
          description: "Translate the missing keys of the project with i18n-tasks.",
          arguments: [
            {name: "locales", description: "Locales to translate, separated by spaces. Default: all.", required: false},
            {name: "pattern", description: "Only keys matching this pattern, e.g. `users.*`.", required: false}
          ]
        }
      ].freeze

      def definitions
        DEFINITIONS
      end

      # @return [Hash, nil] nil for an unknown prompt
      def get(name, args)
        return unless name == "translate_missing"

        locales = args["locales"].to_s.split(/[\s,]+/).reject(&:empty?)
        pattern = args["pattern"].to_s.strip
        scope = [
          locales.any? ? "for the locales #{locales * ", "}" : "for all the locales",
          ("for the keys matching `#{pattern}`" unless pattern.empty?)
        ].compact.join(" and ")
        {
          description: "Translate the missing keys #{scope}",
          messages: [{role: "user", content: {type: "text", text: translate_missing_text(scope, locales, pattern)}}]
        }
      end

      private

      def translate_missing_text(scope, locales, pattern)
        arguments = {locales: locales.presence, pattern: pattern.presence}.compact
        <<~TEXT
          Translate the missing keys of this project #{scope}, using the i18n-tasks tools.

          1. Call `project_info` to learn the base locale and the locales.
          2. Call `list_missing_translations` with #{arguments.empty? ? "no arguments" : arguments.to_json}. Work through the items a page at a time: translate and save a page (step 4), then call it again with the same arguments. Saved keys leave the list, so keep calling from the start until it is empty. Use `offset` only to skip past items you could not translate.
          3. Translate each item into its `locale`:
             - `diff`: translate `source_value` from `source_locale`.
             - `used`: the key has no value yet. Write one from its `default`, the key's name and its `usages`.
             - `plural`: add the `missing_forms`, using `present_forms` and `base_forms` for the meaning.
             Every item lists the interpolation variables it must keep under `interpolations`.
          4. Save the translations with `write_translations`. Fix and resend anything listed under `rejected` or `warnings`.
          5. Call `check_interpolations` for the locales you translated and fix what it reports.
          6. Summarize what you translated, per locale, and anything you were unsure of.

          #{TRANSLATION_RULES}
        TEXT
      end
    end
  end
end
