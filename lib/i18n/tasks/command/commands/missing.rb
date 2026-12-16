# frozen_string_literal: true

require "i18n/tasks/command/collection"

module I18n::Tasks
  module Command
    module Commands
      module Missing
        include Command::Collection

        missing_types = I18n::Tasks::MissingKeys.missing_keys_types
        arg :missing_types,
          "-t",
          "--types #{missing_types * ","}",
          Array,
          t("i18n_tasks.cmd.args.desc.missing_types", valid: missing_types * ", "),
          parser: OptionParsers::Enum::ListParser.new(
            missing_types,
            proc do |invalid, valid|
              I18n.t("i18n_tasks.cmd.errors.invalid_missing_type",
                invalid: invalid * ", ", valid: valid * ", ", count: invalid.length)
            end
          )

        cmd :missing,
          pos: "[locale ...]",
          desc: t("i18n_tasks.cmd.desc.missing"),
          args: %i[locales out_format missing_types pattern]

        def missing(opt = {})
          forest = i18n.missing_locale_forest(**opt.slice(:locales, :base_locale, :types))
          select_key_pattern!(forest, opt[:pattern])
          print_forest forest, opt, :missing_keys
          :exit1 unless forest.empty?
        end

        cmd :translate_missing,
          pos: "[locale ...]",
          desc: t("i18n_tasks.cmd.desc.translate_missing"),
          args: [:locales, :locale_to_translate_from, arg(:out_format).from(1), :translation_backend, :pattern]

        def translate_missing(opt = {})
          missing = i18n.missing_diff_locale_forest(opt[:locales], opt[:from])
          select_key_pattern!(missing, opt[:pattern])
          # Copies of the missing keys, put under locale roots in place: translation backends get them as before
          missing = missing.to_siblings!

          backend = opt[:backend].presence || i18n.translation_config[:backend]
          translated = i18n.translate_forest missing, from: opt[:from], backend: backend.to_sym
          i18n.data.merge! translated
          log_stderr t("i18n_tasks.translate_missing.translated", count: translated.leaves.count)
          print_forest translated, opt
        end

        cmd :add_missing,
          pos: "[locale ...]",
          desc: t("i18n_tasks.cmd.desc.add_missing"),
          args: [:locales, :out_format, :pattern, arg(:value) + [{default: "%{value_or_default_or_human_key}"}],
            ["--nil-value", "Set value to nil. Takes precedence over the value argument."]]

        # Merge base locale first, as this may affect the value for the other locales
        def add_missing(opt = {}) # rubocop:disable Metrics/AbcSize
          # The values the keys added to the base locale had before `--value` was applied, by path without the locale
          base_values = {}
          [
            [i18n.base_locale] & opt[:locales],
            opt[:locales] - [i18n.base_locale]
          ].reject(&:empty?).each_with_object(i18n.empty_forest) do |locales, added|
            missing = i18n.missing_locale_forest(locales: locales, **opt.slice(:types, :base_locale))
            select_key_pattern!(missing, opt[:pattern])
            # The missing keys are copies: their trees are put under locale roots in place. As before, `%{key}` sees
            # the keys with the locale, and `--pattern` without it
            forest = missing.to_siblings!
            restore_base_values!(forest, base_values)
            record_base_values!(forest, base_values) if locales.include?(i18n.base_locale)
            forest.set_each_value!(opt[:"nil-value"] ? nil : opt[:value])
            i18n.data.merge! forest
            added.merge! forest
          end.tap do |added|
            log_stderr t("i18n_tasks.add_missing.added", count: added.leaves.count)
            print_forest added, opt
          end
        end

        private

        # The other locales take a key missing from them from the base locale. When add-missing has just added that
        # key to the base locale, give them the value it had before `--value` was applied, so that `%{value}` is
        # applied once: "TODO %{value}" gives "TODO " in every locale for a key missing from all of them, not
        # "TODO TODO " in the other locales.
        def restore_base_values!(forest, base_values)
          return if base_values.empty?

          forest.key_paths do |path, node|
            next unless node.data[:missing_diff_locale] == i18n.base_locale

            key = path.drop(1)
            node.value = base_values[key] if base_values.key?(key)
          end
        end

        def record_base_values!(forest, base_values)
          forest.key_paths do |path, node|
            base_values[path.drop(1)] = node.value if path.first == i18n.base_locale
          end
        end
      end
    end
  end
end
