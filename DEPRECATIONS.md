# Deprecations

Everything that prints a `[DEPRECATED]` warning, and what to use instead. Remove these in the next major release.

| Deprecated | Use instead | Warned in | Since | Remove in |
| --- | --- | --- | --- | --- |
| `relative_roots` at the top level of the config | `search.relative_roots` | `lib/i18n/tasks/configuration.rb` | v0.6.0 | next major |
| `search.exclude_method_name_paths` | `search.relative_exclude_method_name_paths` | `lib/i18n/tasks/configuration.rb` | v1.0.10 | next major |
| `search.scanner` | `search.scanners`, an array of `[ScannerClass, options]` | `lib/i18n/tasks/used_keys.rb` | v0.9.0 | next major |
| `search.ignore_lines` | the `ignore_lines` option of the pattern scanner | `lib/i18n/tasks/used_keys.rb` | v0.9.0 | next major |
| `search.include` | `search.only` | `lib/i18n/tasks/used_keys.rb` | v0.9.0 | next major |
| `translation.api_key` for Google Translate | `translation.google_translate_api_key` | `lib/i18n/tasks/translators/google_translator.rb` | v0.9.22 | next major |
| A DeepL target language without a variant, e.g. `en` or `pt` | a specific variant, e.g. `en-US` or `pt-BR`, or `translation.deepl_locale_aliases` | `lib/i18n/tasks/translators/deepl_translator.rb` | v1.0.13 | next major |
| `RubyAstScanner` | `RubyScanner` | `lib/i18n/tasks/scanners/ruby_scanner.rb` | v1.1.0 | next major |
| `PrismScanner` | `RubyScanner` with `prism: "rails"` or `prism: "ruby"` | `lib/i18n/tasks/scanners/ruby_scanner.rb` | v1.1.0 | next major |
| `BaseTask#missing_diff_forest` | `missing_diff_locale_forest(locales, base).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#prunable_keys` | `prunable_locale_forest(base_locale:, locales:).to_siblings` | `lib/i18n/tasks/prune.rb` | Unreleased | next major |
| `BaseTask#missing_used_forest` | `missing_used_locale_forest(locales).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#missing_plural_forest` | `missing_plural_locale_forest(locales).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#missing_diff_tree` | `Data::LocaleForest.new(locale => missing_diff_keys(locale, compared_to)).to_siblings` (`missing_diff_keys` alone has no locale root: its keys need `root: true`) | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#missing_used_tree` | `Data::LocaleForest.new(locale => missing_used_keys(locale, used_keys)).to_siblings`; `used_keys` is a key tree, not the `used:` forest with its `used` root: `Data::LocaleForest.detach(used.get("used").children)` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#equal_values_tree` | `Data::LocaleForest.new(locale => equal_values_keys(locale, locale_tree_view(compare_to))).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#locale_key_missing?` | `!key_value?(key, locale) && !external_key?(key, locale) && !ignore_key?(key, :missing, locale)`; `missing` no longer calls it, nor `key_value?` or `external_key?` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |

## To deprecate

These print no warning yet, because specs that apps copied from `templates/rspec/i18n_spec.rb` or `templates/minitest/i18n_test.rb` call them, and the templates used them until Unreleased. Before the next major release, deprecate them with `warn_deprecated_method` and move each to the table above, then remove them in the major after that. Add an "Upgrading" note to CHANGES.md that tells apps to copy the template again.

- `BaseTask#missing_keys`: use `missing_locale_forest`, and `key_count` instead of `leaves.count`.
- `BaseTask#unused_keys`: use `unused_locale_forest`.
- `BaseTask#inconsistent_interpolations`: use `inconsistent_interpolations_locale_forest`.
- `BaseTask#eq_base_keys` and `BaseTask#reserved_interpolations`: no template calls them, but apps' own specs may. Use `eq_base_locale_forest` and `reserved_interpolations_locale_forest`.

The major release that removes these should also ship an agent skill for users in `skills/` that upgrades an app: it copies the template again and replaces calls to the removed methods.

When you add a `warn_deprecated` or `warn_deprecated_method` call, add a row here; `spec/deprecations_doc_spec.rb` checks that each call has one. When releasing, replace "Unreleased" with the version. When releasing a major version, remove what is listed here and its rows, and deprecate what "To deprecate" lists.
