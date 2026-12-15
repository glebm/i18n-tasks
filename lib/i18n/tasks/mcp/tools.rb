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
      DEFAULT_LIMIT = 100
      # `eq_base` is opt-in: a value equal to the base locale's is often meant to be, e.g. "OK" or a brand name.
      MISSING_TYPES = (MissingKeys::MISSING_TYPES + %w[eq_base]).freeze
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
                       "where the source is searched for keys, and how many keys each locale is missing " \
                       "(`missing`, as `list_missing_translations` counts them by default). Call this first.",
          inputSchema: {type: "object", properties: {}},
          annotations: {readOnlyHint: true}
        },
        {
          name: "list_missing_translations",
          description: "The keys to translate. Each item has the locale and key to translate, its type, " \
                       "and what to translate from:\n" \
                       "- `diff`: the key is in `source_locale` but not in `locale`; translate `source_value`. " \
                       "Keys missing only from the base locale are listed when it is in `locales` by name.\n" \
                       "- `used`: the key is used in the code but has no value in `locale`; write one from the " \
                       "key, its `default` and its `usages`, or translate `source_value` when the base locale has one.\n" \
                       "- `plural`: the plural key lacks the `missing_forms` the language needs; " \
                       "`present_forms` has the forms it has.\n" \
                       "- `eq_base`: only if requested in `types`. The value in `locale` is the same as the base " \
                       "locale's, so it is probably untranslated; translate `source_value`. If it is right as it is, " \
                       "skip it: the project can list it under `ignore_eq_base`.\n" \
                       "`diff` and `eq_base` items have `usages` too when the key is used in the source.\n" \
                       "`interpolations` lists the variables, such as `%{name}`, that the translation must keep " \
                       "unchanged. Only values that are text are listed: copy numbers, booleans and symbols with " \
                       "`i18n-tasks add-missing`. Write the translations with `write_translations`. Written keys " \
                       "leave this list, so after writing, list again from offset 0 instead of using `next_offset`.",
          inputSchema: {
            type: "object",
            properties: {
              locales: LOCALES_PROPERTY,
              types: {
                type: "array",
                items: {type: "string", enum: MISSING_TYPES},
                description: "The types of keys to list. Default: `used`, `diff` and `plural`."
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
          description: "Write translations of one locale to its locale files, as `i18n-tasks normalize` would place them. " \
                       "Keys are full keys without the locale, e.g. `users.show.title`. A value is a string, " \
                       "an array of strings, or an object of plural forms such as `{\"one\": ..., \"other\": ...}`. " \
                       "A translation whose interpolation variables differ from the base locale's value is " \
                       "rejected and not written; the result lists it with the expected variables. " \
                       "Plural forms are checked as a group once written: forms that do not match the base " \
                       "locale's are written and listed under `warnings`, to fix and write again. " \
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
          annotations: {destructiveHint: true, idempotentHint: true}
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
          name: "check_interpolations",
          description: "Translations whose interpolation variables, such as `%{name}`, differ from those of " \
                       "the base locale. Plural forms are checked against the counts each form is used for.",
          inputSchema: {
            type: "object",
            properties: {locales: LOCALES_PROPERTY, limit: LIMIT_PROPERTY, offset: OFFSET_PROPERTY}
          },
          annotations: {readOnlyHint: true}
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
        # Lookups cached for the task of this call only
        @base_keys = @used_defaults = nil
        send(name, @task_factory.call, args)
      end

      private

      def project_info(task, _args)
        config = task.config_for_inspect
        {
          base_locale: task.base_locale,
          locales: task.locales,
          data: config["data"].slice("read", "write"),
          search: {paths: config.dig("search", "paths"), strict: task.search_config[:strict]},
          missing: missing_counts(task)
        }
      end

      def list_missing_translations(task, args)
        types = Array(args["types"]).presence || MissingKeys::MISSING_TYPES
        invalid = types - MISSING_TYPES
        fail CommandError, "invalid types: #{invalid * ", "}" if invalid.any?

        rows = missing_rows(task, locales_arg(task, args), types, args["pattern"],
          base_diff: Array(args["locales"]).map(&:to_s).include?(task.base_locale))
        used = nil
        page({base_locale: task.base_locale}, :items, rows, args) do |locale, key, node|
          item = missing_item(task, locale, key, node)
          if %w[diff eq_base].include?(item[:type])
            used ||= used_occurrences(task)
            # A plural form is used through its group, as in `t "apples", count: n` for `apples.one`
            occurrences = used[key] || (used[key.sub(/\.[^.]+\z/, "")] if plural_form?(task, key))
            item[:usages] = usages(occurrences) if occurrences
          end
          item
        end
      end

      # @return [Hash{String => Integer}] the number of keys to translate per locale, for the default types
      def missing_counts(task)
        counts = task.locales.to_h { |locale| [locale, 0] }
        missing_rows(task, task.locales, MissingKeys::MISSING_TYPES, nil).each { |locale, _key, _node| counts[locale] += 1 }
        counts
      end

      # @return [Hash{String => Array}] the occurrences of each key used in the source
      def used_occurrences(task)
        task.used_tree.flat_map { |root| root.children.keys.to_a }
          .to_h { |key, node| [key, node.data[:occurrences]] }
          .select { |_key, occurrences| occurrences.present? }
      end

      # The rows of each kind are collected separately: merged into one tree, an `eq_base` form such as
      # `apples.one` would turn the `apples` item of a `plural` result into a parent and hide it.
      #
      # The base locale's `diff` items are keys that only other locales have, often keys removed from the base locale:
      # they are listed only when the base locale is asked for by name.
      def missing_rows(task, locales, types, pattern, base_diff: false)
        missing_types = types - %w[eq_base]
        forests = []
        forests << task.missing_locale_forest(locales: locales, types: missing_types.map(&:to_sym)) if missing_types.any?
        forests << task.eq_base_locale_forest(locales: locales) if types.include?("eq_base")
        forests.flat_map { |forest| sorted_rows(filter_forest(task, forest, pattern)) }
          .select { |locale, _, node| translatable?(node) && (base_diff || !base_diff_item?(task, locale, node)) }
          .sort_by { |locale, key, _| [locale, key] }
      end

      def missing_item(task, locale, key, node)
        case node.data[:type]
        when :missing_used
          occurrences = node.data[:occurrences] || []
          default = occurrences.detect { |occ| occ.default_arg.presence }&.default_arg
          base = text_value(task.t(key, task.base_locale)) unless locale == task.base_locale
          {locale: locale, key: key, type: "used", default: default, usages: usages(occurrences),
           source_locale: (task.base_locale if base), source_value: base,
           interpolations: variables(task, *(base ? Array(base) : default_values(default)))}.compact
        when :missing_plural
          base_forms = task.t(key, task.base_locale)
          {locale: locale, key: key, type: "plural", present_forms: node.value, missing_forms: node.data[:missing_keys],
           base_forms: (base_forms if base_forms.is_a?(Hash)),
           interpolations: variables(task, *Array(base_forms.try(:values)), *node.value.values)}.compact
        when :eq_base
          {locale: locale, key: key, type: "eq_base", source_locale: task.base_locale,
           source_value: node.value, interpolations: variables(task, *Array(node.value))}
        else
          {locale: locale, key: key, type: "diff", source_locale: node.data[:missing_diff_locale],
           source_value: node.value, interpolations: variables(task, *Array(node.value))}
        end
      end

      def get_translations(task, args)
        locales = locales_arg(task, args)
        keys = Array(args["keys"])
        if args["pattern"].present?
          pattern = task.compile_key_pattern(args["pattern"])
          keys |= locales.flat_map { |locale| task.locale_tree(locale).grep_keys(pattern, root: true).key_names(root: true) }
        end
        fail CommandError, "pass keys or a pattern" if args["keys"].blank? && args["pattern"].blank?

        page({}, :translations, keys.uniq.sort, args) do |key|
          {key: key, values: locales.to_h { |locale| [locale, task.t(key, locale)] }}
        end
      end

      def write_translations(task, args) # rubocop:disable Metrics/AbcSize
        locale = args["locale"].to_s
        fail CommandError, "locale is required, one of: #{task.locales * ", "}" if locale.blank?
        fail CommandError, "unknown locale #{locale.inspect}, the locales are: #{task.locales * ", "}" unless task.locales.include?(locale)

        translations = args["translations"]
        fail CommandError, "translations is required: an object of keys to values" if translations.nil?
        fail CommandError, "translations must be an object of keys to values" unless translations.is_a?(Hash)

        checked = flatten_translations(translations).map { |key, value| [key, value, invalid_value(task, locale, key, value)] }
        reject_clashes!(checked)
        accepted, rejected = checked.partition { |_key, _value, error| error.nil? }
        overwritten = accepted.filter_map { |key, _value| key unless task.t(key, locale).nil? }
        unless accepted.empty?
          task.data.merge!(Data::Tree::Siblings.from_flat_pairs(accepted.map { |key, value, _| ["#{locale}.#{key}", value] }))
        end

        {
          locale: locale,
          written: accepted.size,
          overwritten: overwritten,
          rejected: rejected.map(&:last),
          warnings: plural_warnings(task, locale, accepted.map(&:first))
        }
      end

      def find_key_usages(task, args)
        tree = task.used_tree(key_filter: args["pattern"].presence, strict: args["strict"])
        rows = tree.flat_map { |root| root.children.keys.to_a }.sort_by(&:first)
        page({}, :keys, rows, args) do |key, node|
          {key: key, usages: usages(node.data[:occurrences] || [], limit: nil)}
        end
      end

      def check_interpolations(task, args)
        forest = task.inconsistent_interpolations_locale_forest(locales: locales_arg(task, args))
        page({base_locale: task.base_locale}, :items, sorted_rows(forest), args) do |locale, key, node|
          {locale: locale, key: key, value: node.value, base_value: base_value(task, key)}
        end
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

      # Checks a value as `check-consistent-interpolations` does. Plural forms are checked as a group, once written.
      # @return [Hash, nil] why the value is rejected, nil if it is valid
      def invalid_value(task, locale, key, value)
        if !value.is_a?(String) && !string_array?(value)
          return {key: key, reason: "the value must be a string, an array of strings, or an object of plural forms"}
        end
        if (reason = invalid_key(task, locale, key))
          return {key: key, reason: reason}
        end
        base_value = task.t(key, task.base_locale)
        unless text?(base_value)
          return {key: key, reason: "the base value is not text: copy it with `i18n-tasks add-missing`"}
        end
        if (reason = invalid_shape(value, base_value))
          return {key: key, reason: reason}
        end

        interpolation_error(task, locale, key, value)
      end

      # @return [String, nil] why the value does not fit the base value's shape, nil if it does
      def invalid_shape(value, base_value)
        return "the value must not be an empty array" if value == [] && base_value != []
        return "the base value is an array: write an array of strings" if base_value.is_a?(Array) && !value.is_a?(Array)

        "the base value is a string: write a string" if base_value.is_a?(String) && !value.is_a?(String)
      end

      # Rejects keys of one write that would overwrite each other: the same key twice, or a key and a key under it.
      def reject_clashes!(checked)
        keys = checked.map { |key, _value, error| SplitKey.split_key(key) if error.nil? }
        checked.each_with_index do |row, i|
          next unless keys[i]

          clash = keys.each_with_index.any? do |other, j|
            next false if j == i || other.nil?

            short, long = [keys[i], other].sort_by(&:size)
            long.first(short.size) == short
          end
          row[2] = {key: row[0], reason: "another key of this write is the same, above or under it: write them separately"} if clash
        end
      end

      # Whether the value can be translated: text, or no value
      def text?(value)
        value.nil? || value.is_a?(String) || value.is_a?(Hash) || string_array?(value)
      end

      # An array of strings, which may hold nil entries like Rails' `abbr_month_names: [~, Jan, ...]`
      def string_array?(value)
        value.is_a?(Array) && value.all? { |entry| entry.nil? || entry.is_a?(String) } && (value.empty? || value.any?(String))
      end

      # Whether a missing key's value can be translated: not a reference, and text if it has a value
      def translatable?(node)
        return false if node.reference?

        !%i[missing_diff eq_base].include?(node.data[:type]) || node.value.is_a?(String) || string_array?(node.value)
      end

      # @return [String, nil] why the key cannot take a value, nil if it can
      def invalid_key(task, locale, key)
        parts = SplitKey.split_key(key)
        if key.blank? || key.start_with?(".") || key.end_with?(".") || parts.any?(&:blank?)
          return "the key must be a full key such as `users.show.title`"
        end
        if parts.first == locale && parts.size > 1 && task.t(key, task.base_locale).nil?
          return "the key must not start with the locale: write `#{parts.drop(1).join(".")}`"
        end
        if task.t(key, locale).is_a?(Hash) || task.t(key, task.base_locale).is_a?(Hash)
          return "the key has nested keys: write those, or plural forms as an object"
        end
        if dotted_segment?(task, key)
          return "a segment of this key contains a dot, which write_translations cannot address: edit the file instead"
        end
        if plural_group?(task, parts[0...-1]) && !task.plural_suffix?(parts.last)
          return "`#{parts[0...-1].join(".")}` is a plural group: `#{parts.last}` is not a plural form"
        end

        parent = (1...parts.size).map { |n| parts.first(n).join(".") }.detect do |prefix|
          [locale, task.base_locale].any? { |loc| !task.t(prefix, loc).nil? && !task.t(prefix, loc).is_a?(Hash) }
        end
        "`#{parent}` has a value of its own in this or the base locale, so it cannot have nested keys" if parent
      end

      def interpolation_error(task, locale, key, value)
        return if plural_form?(task, key) || task.ignore_key?(key, :inconsistent_interpolations)

        base_value = text_value(task.t(key, task.base_locale))
        if base_value
          # The base locale's own value is what the others are checked against
          return if locale == task.base_locale

          # Arrays are compared by the variables of all their strings together
          expected = variables(task, *Array(base_value))
        elsif (default = used_default(task, key))
          # With no base value, the `default:` in the code says what the value is for
          expected = variables(task, *default_values(default))
        else
          return
        end
        actual = variables(task, *Array(value))
        return if expected == actual

        {key: key, reason: "the interpolation variables differ from the #{base_value ? "base locale's" : "`default:` in the code"}",
         expected: expected, actual: actual, base_value: base_value, default: (default unless base_value)}.compact
      end

      # Writing the locale makes the task read it again, so the check sees the written forms.
      def plural_warnings(task, locale, keys)
        written = keys.select { |key| plural_form?(task, key) }.to_set
        return [] if written.empty? || locale == task.base_locale

        task.inconsistent_interpolations_locale_forest(locales: [locale]).keys.filter_map do |_locale, path, node|
          key = path.to_s
          next unless written.include?(key)

          {key: key, reason: "the interpolation variables do not match the base locale's plural forms",
           value: node.value, base_value: base_value(task, key)}
        end
      end

      # The base value of a key, or of its plural group for a plural form the base locale does not have
      def base_value(task, key)
        value = task.t(key, task.base_locale)
        return value unless value.nil?

        *group, form = SplitKey.split_key(key)
        task.t(group.join("."), task.base_locale) if task.plural_suffix?(form) && group.any?
      end

      # Whether the key exists in the base locale only through a segment with a dot in it, like `d: {"with.dot": ...}`.
      # Written as given, such a key would be split at every dot and land somewhere else.
      def dotted_segment?(task, key)
        return false unless task.t(key, task.base_locale).nil?

        @base_keys ||= task.locale_tree(task.base_locale).key_names(root: true).to_set
        @base_keys.include?(key)
      end

      def plural_group?(task, group)
        group.any? && task.plural_forms?(task.node(group.join("."), task.base_locale)&.children)
      end

      # A key of the base locale that only other locales have. One the code uses is kept: it is a `used` key too.
      def base_diff_item?(task, locale, node)
        locale == task.base_locale && node.data[:type] == :missing_diff && node.data[:occurrences].blank?
      end

      # A string or array of strings, else nil
      def text_value(value)
        value if value.is_a?(String) || string_array?(value)
      end

      def default_values(default)
        default.is_a?(Hash) ? default.values : Array(default)
      end

      # The `default:` of the first call to the key that has one
      def used_default(task, key)
        @used_defaults ||= used_occurrences(task).transform_values do |occurrences|
          occurrences.detect { |occ| occ.default_arg.presence }&.default_arg
        end
        @used_defaults[key]
      end

      # Whether the key is a form of a plural group of the base locale, such as `apples.few` for `apples.{one,other}`
      def plural_form?(task, key)
        *group, form = SplitKey.split_key(key)
        task.plural_suffix?(form) && plural_group?(task, group)
      end

      def usages(occurrences, limit: MAX_USAGES)
        list = limit ? occurrences.first(limit) : occurrences
        list.map { |occ| {path: occ.path, line_num: occ.line_num, line: occ.line&.scrub&.strip} }
      end

      def variables(task, *values)
        values.compact.reduce(Set.new) { |vars, value| vars | task.interpolation_variables(value) }.to_a.sort
      end

      def locales_arg(task, args)
        locales = Array(args["locales"]).map(&:to_s).presence || task.locales
        unknown = locales - task.locales
        fail CommandError, "unknown locales: #{unknown * ", "}; the locales are: #{task.locales * ", "}" if unknown.any?

        locales
      end

      def filter_forest(task, forest, pattern)
        return forest if pattern.blank?

        regexp = task.compile_key_pattern(pattern)
        forest.select_keys { |_locale, path, _node| regexp.match?(path.to_s) }
      end

      # @return [Array<[String, String, Node]>] the locale, key and node of each leaf, sorted by locale and key
      def sorted_rows(forest)
        forest.keys.map { |locale, path, node| [locale, path.to_s, node] }.sort_by { |locale, key, _| [locale, key] }
      end

      # Builds the items of the requested page only.
      def page(result, name, rows, args, &item)
        limit = (args["limit"] || DEFAULT_LIMIT).to_i.clamp(1, nil)
        offset = args["offset"].to_i.clamp(0, nil)
        slice = rows[offset, limit] || []
        result.merge(:total => rows.size, :offset => offset, name => slice.map(&item)).tap do |page|
          page[:next_offset] = offset + slice.size if offset + slice.size < rows.size
        end
      end
    end
  end
end
