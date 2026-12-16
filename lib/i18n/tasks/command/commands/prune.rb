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
          prune_locales = i18n.locales - [base_locale]
          diff_forest = i18n.prunable_locale_forest(base_locale: i18n.base_locale, locales: prune_locales)

          # With only the base locale there is nothing to compare, so there is no locale to name
          if prune_locales.any?
            print_info t("i18n_tasks.prune.title", locales: prune_locales.join(", "), base_locale: base_locale)
          end

          if diff_forest.empty?
            print_success(t("i18n_tasks.prune.count", count: 0))
            return
          end

          count = diff_forest.key_count
          # Only the locales that have keys to prune, as remove-unused names them
          locales_with_keys = diff_forest.each_locale.reject { |_locale, tree| tree.empty? }.map(&:first).join(", ")

          terminal_report.show_tree(diff_forest)
          print_error(t("i18n_tasks.prune.count", count:, locales: locales_with_keys))

          # The user should confirm before we proceed with the deletion unless the force option is set
          unless opts[:confirm] || agree(t("i18n_tasks.common.continue_q"))
            return
          end

          i18n.data.config = i18n.data.config.merge(sort: false) if opts[:"keep-order"]
          # Copies of the keys to prune, put under locale roots in place, as custom data adapters expect them
          i18n.data.remove_by_key!(diff_forest.to_siblings!)
          print_success(t("i18n_tasks.prune.pruned", count:, locales: locales_with_keys))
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
