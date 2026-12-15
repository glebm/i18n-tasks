module I18n::Tasks
  module Command
    module Commands
      module Prune
        include ::I18n::Tasks::Command::Collection

        arg :keep_order,
          "-k",
          "--keep-order",
          t("i18n_tasks.cmd.args.desc.keep_order")

        cmd :prune, desc: t("i18n_tasks.cmd.desc.prune"), args: %i[confirm keep_order]
        def prune(opts = {})
          diff_forest = i18n.prunable_locale_forest(
            base_locale: i18n.base_locale,
            locales: i18n.locales - [base_locale]
          )

          print_info t("i18n_tasks.prune.title", locales: locales.join(", "), base_locale: base_locale)

          if diff_forest.empty?
            print_success(t("i18n_tasks.prune.count", count: 0))
            return
          end

          count = diff_forest.key_count

          terminal_report.show_tree(diff_forest)
          print_error(t("i18n_tasks.prune.count", count:, locales: locales.join(", ")))

          # The user should confirm before we proceed with the deletion unless the force option is set
          unless opts[:confirm] || agree(t("i18n_tasks.common.continue_q"))
            return
          end
          print_success(t("i18n_tasks.prune.pruned", count:, locales: locales.join(", ")))

          i18n.data.config = i18n.data.config.merge(sort: false) if opts[:"keep-order"]
          # Copies of the keys to prune, put under locale roots in place, as custom data adapters expect them
          i18n.data.remove_by_key!(diff_forest.to_siblings!)
        end

        private

        def print_success(message)
          log_stderr(Rainbow("✓ #{message}").green.bright)
        end

        def print_error(message)
          log_stderr(Rainbow(message).red.bright)
        end

        def print_info(message)
          log_stderr(message)
        end
      end
    end
  end
end
