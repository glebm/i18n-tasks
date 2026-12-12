# frozen_string_literal: true

require "set"

module I18n::Tasks
  module MCP
    # The tools the MCP server offers to an AI agent, such as Claude Code.
    #
    # i18n-tasks finds what needs translating, and writes and checks the translations; the agent translates.
    # This lets any agent translate with the model it already uses, so no translation backend is needed for it.
    #
    # Each call reads the locale files and the source again, so the agent sees the changes it made in between.
    class Tools # rubocop:disable Metrics/ClassLength
      DEFAULT_LIMIT = 200
      MAX_USAGES = 3

      LOCALES_PROPERTY = {
        type: "array",
        items: {type: "string"},
        description: "Locales to work on. Default: all the configured locales."
      }.freeze
      PATTERN_PROPERTY = {
        type: "string",
        description: "Only keys matching this pattern, e.g. `users.*` or `{users,admin}.*.title`. " \
                     "`*` matches anything, `:` a single key segment."
      }.freeze
      LIMIT_PROPERTY = {
        type: "integer",
        minimum: 1,
        description: "The most items to return. Default: #{DEFAULT_LIMIT}."
      }.freeze
      OFFSET_PROPERTY = {
        type: "integer",
        minimum: 0,
        description: "The number of items to skip, to page through the results. Default: 0."
      }.freeze
      STRICT_PROPERTY = {
        type: "boolean",
        description: "If false, keys used dynamically, e.g. `t(\"cats.\#{name}\")`, count as used. " \
                     "Default: the `search.strict` setting."
      }.freeze

      DEFINITIONS = [
        {
          name: "project_info",
          description: "The i18n setup of the project: the base locale, the locales, where the locale files are, " \
                       "and where the source is searched for keys. Call this first.",
          inputSchema: {type: "object", properties: {}},
          annotations: {readOnlyHint: true}
        },
        {
          name: "list_missing_translations",
          description: "The keys to translate. Each item has the locale and key to translate, its type, " \
                       "and what to translate from:\n" \
                       "- `diff`: the key is in `source_locale` but not in `locale`; translate `source_value`.\n" \
                       "- `used`: the key is used in the code but has no value in `locale`; write one from the " \
                       "key, its `default` and its `usages`.\n" \
                       "- `plural`: the plural key lacks the `missing_forms` the language needs; " \
                       "`present_forms` has the forms it has.\n" \
                       "`interpolations` lists the variables, such as `%{name}`, that the translation must keep " \
                       "unchanged. Write the translations with `write_translations`.",
          inputSchema: {
            type: "object",
            properties: {
              locales: LOCALES_PROPERTY,
              types: {
                type: "array",
                items: {type: "string", enum: MissingKeys::MISSING_TYPES},
                description: "The types of missing keys. Default: all."
              },
              pattern: PATTERN_PROPERTY,
              limit: LIMIT_PROPERTY,
              offset: OFFSET_PROPERTY
            }
          },
          annotations: {readOnlyHint: true}
        },
        {
          name: "get_translations",
          description: "The values of keys in the locale files, by key and then by locale. " \
                       "Use it to see how the project already translates related keys, so that the words and tone " \
                       "stay consistent.",
          inputSchema: {
            type: "object",
            properties: {
              keys: {type: "array", items: {type: "string"}, description: "Full keys, e.g. `users.show.title`."},
              pattern: PATTERN_PROPERTY,
              locales: LOCALES_PROPERTY,
              limit: LIMIT_PROPERTY,
              offset: OFFSET_PROPERTY
            }
          },
          annotations: {readOnlyHint: true}
        },
        {
          name: "write_translations",
          description: "Write translations of one locale to its locale files, as `normalize` would place them. " \
                       "Keys are full keys without the locale, e.g. `users.show.title`. A value is a string, " \
                       "an array of strings, or an object of plural forms such as `{\"one\": ..., \"other\": ...}`. " \
                       "A translation whose interpolation variables differ from the base locale's value is " \
                       "rejected and not written; the result lists it with the expected variables. " \
                       "Existing values are replaced; the result lists them under `overwritten`.",
          inputSchema: {
            type: "object",
            properties: {
              locale: {type: "string", description: "The locale of the translations."},
              translations: {
                type: "object",
                description: "The translations, by full key.",
                additionalProperties: {
                  anyOf: [
                    {type: "string"},
                    {type: "array", items: {type: "string"}},
                    {type: "object", additionalProperties: {type: "string"}}
                  ]
                }
              }
            },
            required: %w[locale translations]
          },
          annotations: {destructiveHint: false, idempotentHint: true}
        },
        {
          name: "find_key_usages",
          description: "Where keys are used in the source: file, line, and the line of code. " \
                       "Use it to see in what context a string is shown, before translating it.",
          inputSchema: {
            type: "object",
            properties: {
              pattern: PATTERN_PROPERTY,
              strict: STRICT_PROPERTY,
              limit: LIMIT_PROPERTY,
              offset: OFFSET_PROPERTY
            }
          },
          annotations: {readOnlyHint: true}
        },
        {
          name: "list_unused_keys",
          description: "Keys in the locale files that the source does not use.",
          inputSchema: {
            type: "object",
            properties: {
              locales: LOCALES_PROPERTY,
              pattern: PATTERN_PROPERTY,
              strict: STRICT_PROPERTY,
              limit: LIMIT_PROPERTY,
              offset: OFFSET_PROPERTY
            }
          },
          annotations: {readOnlyHint: true}
        },
        {
          name: "check_interpolations",
          description: "Translations whose interpolation variables, such as `%{name}`, differ from those of " \
                       "the base locale. Plural forms are checked against the counts each form is used for.",
          inputSchema: {
            type: "object",
            properties: {locales: LOCALES_PROPERTY, limit: LIMIT_PROPERTY, offset: OFFSET_PROPERTY}
          },
          annotations: {readOnlyHint: true}
        },
        {
          name: "normalize",
          description: "Sort the keys of the locale files and move them to the files they belong in, " \
                       "as `i18n-tasks normalize` does.",
          inputSchema: {type: "object", properties: {locales: LOCALES_PROPERTY}},
          annotations: {destructiveHint: false, idempotentHint: true}
        }
      ].freeze

      # @param task_factory [#call] returns a new {I18n::Tasks::BaseTask}
      def initialize(task_factory)
        @task_factory = task_factory
      end

      def definitions
        DEFINITIONS
      end

      def tool?(name)
        DEFINITIONS.any? { |definition| definition[:name] == name }
      end

      # @return [Hash] the result of the tool, ready to be serialized to JSON
      def call(name, args)
        fail ArgumentError, "unknown tool: #{name}" unless tool?(name)

        send(name, @task_factory.call, args || {})
      end

      private

      def project_info(task, _args)
        config = task.config_for_inspect
        {
          base_locale: task.base_locale,
          locales: task.locales,
          data: config["data"].slice("read", "write"),
          search: {paths: config.dig("search", "paths"), strict: task.search_config[:strict]}
        }
      end

      def list_missing_translations(task, args)
        types = Array(args["types"]).presence || MissingKeys::MISSING_TYPES
        invalid = types - MissingKeys::MISSING_TYPES
        fail CommandError, "invalid types: #{invalid * ", "}" if invalid.any?

        forest = task.missing_keys(locales: locales_arg(task, args), types: types.map(&:to_sym))
        forest = filter_forest(task, forest, args["pattern"])
        items = forest.flat_map do |root|
          root.keys.filter_map { |key, node| missing_item(task, root.key, key, node) }
        end
        page({base_locale: task.base_locale}, :items, sort_items(items), args)
      end

      def missing_item(task, locale, key, node)
        case node.data[:type]
        when :missing_used
          occurrences = node.data[:occurrences] || []
          default = occurrences.map(&:default_arg).compact.first
          {locale: locale, key: key, type: "used", default: default, usages: usages(occurrences),
           interpolations: variables(task, default)}.compact
        when :missing_plural
          base_forms = task.t(key, task.base_locale)
          {locale: locale, key: key, type: "plural", present_forms: node.value, missing_forms: node.data[:missing_keys],
           base_forms: (base_forms if base_forms.is_a?(Hash)),
           interpolations: variables(task, *Array(base_forms.try(:values)), *node.value.values)}.compact
        else
          return if node.reference?

          {locale: locale, key: key, type: "diff", source_locale: node.data[:missing_diff_locale],
           source_value: node.value, interpolations: variables(task, *Array(node.value))}
        end
      end

      def get_translations(task, args)
        locales = locales_arg(task, args)
        keys = Array(args["keys"])
        if args["pattern"].present?
          pattern_re = task.compile_key_pattern(args["pattern"])
          keys |= locales.flat_map { |locale| task.own_locale_tree(locale).keys.map { |key, _node| key } }
            .select { |key| key =~ pattern_re }
        end
        fail CommandError, "pass keys or a pattern" if keys.empty?

        items = keys.uniq.sort.map do |key|
          {key: key, values: locales.to_h { |locale| [locale, task.t(key, locale)] }}
        end
        page({}, :translations, items, args)
      end

      def write_translations(task, args) # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
        locale = args["locale"].to_s
        fail CommandError, "unknown locale #{locale.inspect}, the locales are: #{task.locales * ", "}" unless task.locales.include?(locale)

        translations = args["translations"]
        fail CommandError, "translations must be an object of keys to values" unless translations.is_a?(Hash)

        accepted = {}
        rejected = []
        overwritten = []
        flatten_translations(translations).each do |key, value|
          if (error = invalid_value(task, locale, key, value))
            rejected << error
            next
          end
          overwritten << key unless task.t(key, locale).nil?
          accepted[key] = value
        end

        unless accepted.empty?
          forest = Data::Tree::Siblings.from_flat_pairs(accepted.map { |key, value| ["#{locale}.#{key}", value] })
          task.data.merge!(forest)
        end

        {
          locale: locale,
          written: accepted.size,
          overwritten: overwritten,
          rejected: rejected,
          warnings: interpolation_warnings(locale, accepted.keys)
        }
      end

      def find_key_usages(task, args)
        tree = task.used_tree(key_filter: args["pattern"].presence, strict: args["strict"])
        items = tree.flat_map do |root|
          root.children.keys.map do |key, node|
            {key: key, usages: usages(node.data[:occurrences] || [], limit: nil)}
          end
        end
        page({}, :keys, items.sort_by { |item| item[:key] }, args)
      end

      def list_unused_keys(task, args)
        forest = task.unused_keys(locales: locales_arg(task, args), strict: args["strict"])
        forest = filter_forest(task, forest, args["pattern"])
        items = forest.flat_map do |root|
          root.keys.map { |key, node| {locale: root.key, key: key, value: node.value} }
        end
        page({}, :items, sort_items(items), args)
      end

      def check_interpolations(task, args)
        forest = task.inconsistent_interpolations(locales: locales_arg(task, args))
        items = forest.flat_map do |root|
          root.keys.map do |key, node|
            {locale: root.key, key: key, value: node.value, base_value: base_value(task, key)}
          end
        end
        page({base_locale: task.base_locale}, :items, sort_items(items), args)
      end

      def normalize(task, args)
        locales = locales_arg(task, args)
        task.normalize_store!(locales: locales)
        {normalized: locales}
      end

      # Plural forms given as an object are written as keys of their own, like `users.count.one`.
      def flatten_translations(translations)
        translations.flat_map do |key, value|
          if value.is_a?(Hash)
            value.map { |form, form_value| ["#{key}.#{form}", form_value] }
          else
            [[key.to_s, value]]
          end
        end
      end

      def invalid_value(task, locale, key, value)
        if !value.is_a?(String) && !(value.is_a?(Array) && value.all?(String))
          return {key: key, reason: "the value must be a string, an array of strings, or an object of plural forms"}
        end
        return if locale == task.base_locale || task.plural_suffix?(SplitKey.split_key(key).last)

        base_value = task.t(key, task.base_locale)
        return unless base_value.is_a?(String) || base_value.is_a?(Array)

        expected = variables(task, *Array(base_value))
        actual = variables(task, *Array(value))
        return if expected == actual

        {key: key, reason: "the interpolation variables differ from the base locale's",
         expected: expected, actual: actual, base_value: base_value}
      end

      # Plural forms are checked after they are written, against the whole group of forms.
      def interpolation_warnings(locale, keys)
        return [] if keys.empty?

        task = @task_factory.call
        return [] if locale == task.base_locale

        written = keys.to_set
        task.inconsistent_interpolations(locales: [locale]).flat_map do |root|
          root.keys.filter_map do |key, node|
            next unless written.include?(key)

            {key: key, reason: "the interpolation variables do not match the base locale's plural forms",
             value: node.value, base_value: base_value(task, key)}
          end
        end
      end

      # The base value of a key, or of its plural group for a plural form the base locale does not have
      def base_value(task, key)
        value = task.t(key, task.base_locale)
        return value unless value.nil?

        *group, form = SplitKey.split_key(key)
        task.t(group.join("."), task.base_locale) if task.plural_suffix?(form) && group.any?
      end

      def usages(occurrences, limit: MAX_USAGES)
        list = limit ? occurrences.first(limit) : occurrences
        list.map { |occ| {path: occ.path, line_num: occ.line_num, line: occ.line&.strip} }
      end

      def variables(task, *values)
        values.reduce(Set.new) { |vars, value| vars | task.interpolation_variables(value) }.to_a.sort
      end

      def locales_arg(task, args)
        locales = Array(args["locales"]).map(&:to_s).presence || task.locales
        unknown = locales - task.locales
        fail CommandError, "unknown locales: #{unknown * ", "}; the locales are: #{task.locales * ", "}" if unknown.any?

        locales
      end

      def filter_forest(task, forest, pattern)
        return forest if pattern.blank?

        pattern_re = task.compile_key_pattern(pattern)
        forest.select_keys { |key, _node| key =~ pattern_re }
      end

      def sort_items(items)
        items.sort_by { |item| [item[:locale].to_s, item[:key]] }
      end

      def page(result, name, items, args)
        limit = (args["limit"] || DEFAULT_LIMIT).to_i.clamp(1, nil)
        offset = args["offset"].to_i.clamp(0, nil)
        slice = items[offset, limit] || []
        result.merge(:total => items.size, :offset => offset, name => slice).tap do |page|
          page[:next_offset] = offset + slice.size if offset + slice.size < items.size
        end
      end
    end
  end
end
