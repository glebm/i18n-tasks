# frozen_string_literal: true

require "i18n/tasks/command/collection"

module I18n::Tasks
  module Command
    module Commands
      module Translate
        include Command::Collection

        cmd :translate,
          pos: "[locale ...]",
          desc: t("i18n_tasks.cmd.desc.translate"),
          args: [:locales, :locale_to_translate_from, arg(:out_format).from(1), :translation_backend, :pattern,
            :confirm]

        def translate(opt = {}) # rubocop:disable Metrics/AbcSize
          fail CommandError, t("i18n_tasks.translate.errors.pattern_required") if opt[:pattern].blank?

          locales = opt[:locales] - [opt[:from]]
          forest = i18n.keys_to_translate(locales: locales, from: opt[:from], pattern: opt[:pattern])
          if forest.empty?
            log_stderr t("i18n_tasks.translate.none", pattern: opt[:pattern], from: opt[:from])
            return
          end

          # Values that are already translated are overwritten, so show what will change first.
          unless opt[:confirm]
            log_stderr t("i18n_tasks.translate.title",
              count: forest.leaves.count, from: opt[:from], locales: forest.map(&:key).join(", "))
            terminal_report.show_tree(forest)
            return unless agree(t("i18n_tasks.common.continue_q"))
          end

          backend = opt[:backend].presence || i18n.translation_config[:backend]
          translated = i18n.translate_forest forest, from: opt[:from], backend: backend.to_sym
          i18n.data.merge! translated
          log_stderr t("i18n_tasks.translate_missing.translated", count: translated.leaves.count)
          left_out = i18n.plural_forms_not_translated(forest)
          log_warn t("i18n_tasks.translate.plural_forms_left", keys: left_out.join(", ")) if left_out.any?
          print_forest translated, opt
        end
      end
    end
  end
end
