# Deprecations

Everything that prints a `[DEPRECATED]` warning, and what to use instead. Remove these in the next major release. "To deprecate" below lists what does not warn yet.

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
| Prism extensions (matchers and key scopes) in `search.ast_matchers` or added with `I18n::Tasks.add_ast_matcher` | `search.extensions` and `I18n::Tasks.add_extension` | `lib/i18n/tasks/scanners/ruby_scanner.rb` | Unreleased | next major |
| `BaseTask#missing_diff_forest` | `missing_diff_locale_forest(locales, base).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#prunable_keys` | `prunable_locale_forest(base_locale:, locales:).to_siblings` | `lib/i18n/tasks/prune.rb` | Unreleased | next major |
| `BaseTask#missing_used_forest` | `missing_used_locale_forest(locales).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#missing_plural_forest` | `missing_plural_locale_forest(locales).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#missing_diff_tree` | `Data::LocaleForest.new(locale => missing_diff_keys(locale, compared_to)).to_siblings` (`missing_diff_keys` alone has no locale root: its keys need `root: true`) | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#missing_used_tree` | `Data::LocaleForest.new(locale => missing_used_keys(locale, used_keys)).to_siblings`; `used_keys` is a key tree, not the `used:` forest with its `used` root: `Data::LocaleForest.detach(used.get("used").children)` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#equal_values_tree` | `Data::LocaleForest.new(locale => equal_values_keys(locale, locale_tree_view(compare_to))).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |
| `BaseTask#data_forest` | `locale_forest_copy(locales).to_siblings(keep_empty: true)` (its locale roots carry no value or data, which only a malformed file such as `en: hello` gives them); to read the stored trees without copying them, `data_view(locales).to_siblings` (the stored nodes: do not change them) | `lib/i18n/tasks/data.rb` | Unreleased | next major |
| `BaseTask#locale_key_missing?` | `!key_value?(key, locale) && !external_key?(key, locale) && !ignore_key?(key, :missing, locale)`; `missing` no longer calls it, nor `key_value?` or `external_key?` | `lib/i18n/tasks/missing_keys.rb` | Unreleased | next major |

## To deprecate

These print no warning yet, because specs that apps copied from `templates/rspec/i18n_spec.rb` or `templates/minitest/i18n_test.rb` call them, and the templates used them until Unreleased. In a minor release before the next major, deprecate them with `warn_deprecated_method` and move each to the table above. Remove them only in a major release after the one that first prints their warning. Add an "Upgrading" note to CHANGES.md that tells apps to copy the template again.

Each of these returns `Siblings` with a locale root per locale. The `_locale_forest` method returns the same keys as a `Data::LocaleForest`; `.to_siblings` on it gives the old shape. To check or count keys, as the templates do, use the forest's `empty?` and `key_count` (instead of `leaves.count`) without converting.

- `BaseTask#missing_keys`: `missing_locale_forest(locales:, types:, base_locale:).to_siblings`
- `BaseTask#unused_keys`: `unused_locale_forest(locales:, strict:).to_siblings`
- `BaseTask#inconsistent_interpolations`: `inconsistent_interpolations_locale_forest(locales:, base_locale:).to_siblings`. Unlike the old method's, the roots of `.to_siblings` do not carry `type: :inconsistent_interpolations`
- `BaseTask#eq_base_keys`: `eq_base_locale_forest(locales:).to_siblings`. No template calls it, but apps' own specs may.
- `BaseTask#reserved_interpolations`: `reserved_interpolations_locale_forest(locales:).to_siblings`. Unlike the old method's, the roots of `.to_siblings` do not carry `type: :inconsistent_interpolations`. No template calls it, but apps' own specs may.

The major release that removes these should also ship an agent skill for users in `skills/` that upgrades an app: it copies the template again and replaces calls to the removed methods.

When you add a `warn_deprecated` or `warn_deprecated_method` call, add a row here; `spec/deprecations_doc_spec.rb` checks that each call has one. When releasing, replace "Unreleased" with the version. When releasing a major version, remove what the table lists and its rows, but not what "To deprecate" lists: those are removed only once a release has printed their warning.
