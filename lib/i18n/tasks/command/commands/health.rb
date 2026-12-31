# frozen_string_literal: true

module I18n::Tasks
  module Command
    module Commands
      module Health
        include Command::Collection

        cmd :health,
          pos: "[locale ...]",
          desc: t("i18n_tasks.cmd.desc.health"),
          args: %i[locales out_format config]

        def health(opt = {})
          forest = i18n.data_view(opt[:locales]).to_siblings
          stats = i18n.forest_stats(forest)
          fail CommandError, t("i18n_tasks.health.no_keys_detected") if stats[:key_count].zero?

          terminal_report.forest_stats forest, stats
          # Before the other checks, which would warn about the same keys
          unresolved = i18n.unresolved_relative_keys
          [
            missing(**opt),
            unused(**opt),
            check_consistent_interpolations(**opt),
            check_reserved_interpolations(**opt),
            check_normalized(**opt),
            report_unresolved_relative_keys(unresolved)
          ].detect { |result| result == :exit1 }
        end

        private

        # On stderr, as the reports on stdout may be in another format, such as JSON
        def report_unresolved_relative_keys(unresolved)
          return if unresolved.empty?

          log_error i18n.unresolved_relative_keys_message(unresolved)
          :exit1
        end
      end
    end
  end
end
