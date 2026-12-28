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
| `deepl-rb` 3.x (its module API) | upgrade to `deepl-rb` 4.x | `lib/i18n/tasks/translators/deepl_translator.rb` | Unreleased | next major |
| `translation.deepl_version` | remove it; it has no effect with `deepl-rb` 4.x | `lib/i18n/tasks/translators/deepl_translator.rb` | Unreleased | next major |
| Subclasses of `I18n::Tasks::Scanners::PrismExtensions::Extension`, `TranslationMethod` and `RailsExtensions` in `search.extensions` | the class of the same name in `I18n::Tasks::Scanners::Extensions`. `match` gets a call instead of a Prism node: see [how to port one](skills/i18n-tasks-prism-extension/references/prism-extensions.md#porting-from-prismextensions) | `lib/i18n/tasks/scanners/ruby_scanner.rb` | Unreleased | 2.0 |
| `RubyAstScanner` | `RubyScanner` | `lib/i18n/tasks/scanners/ruby_scanner.rb` | v1.1.0 | next major |
| `PrismScanner` | `RubyScanner` with `mode: "rails"` or `mode: "ruby"` | `lib/i18n/tasks/scanners/ruby_scanner.rb` | v1.1.0 | next major |
| `BaseTask#missing_diff_forest` | `missing_diff_locale_forest(locales, base).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#prunable_keys` | `prunable_locale_forest(base_locale:, locales:).to_siblings` | `lib/i18n/tasks/prune.rb` | v1.3.0 | next major |
| `BaseTask#missing_used_forest` | `missing_used_locale_forest(locales).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#missing_plural_forest` | `missing_plural_locale_forest(locales).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#missing_diff_tree` | `Data::LocaleForest.new(locale => missing_diff_keys(locale, compared_to)).to_siblings` (`missing_diff_keys` alone has no locale root: its keys need `root: true`) | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#missing_used_tree` | `Data::LocaleForest.new(locale => missing_used_keys(locale, used_keys)).to_siblings`; `used_keys` is a key tree, not the `used:` forest with its `used` root: `Data::LocaleForest.detach(used.get("used").children)` | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#equal_values_tree` | `Data::LocaleForest.new(locale => equal_values_keys(locale, locale_tree_view(compare_to))).to_siblings` | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#data_forest` | `locale_forest_copy(locales).to_siblings(keep_empty: true)` (its locale roots carry no value or data, which only a malformed file such as `en: hello` gives them); to read the stored trees without copying them, `data_view(locales).to_siblings` (the stored nodes: do not change them) | `lib/i18n/tasks/data.rb` | v1.3.0 | next major |
| `BaseTask#locale_key_missing?` | `!key_value?(key, locale) && !external_key?(key, locale) && !ignore_key?(key, :missing, locale)`; `missing` no longer calls it, nor `key_value?` or `external_key?` | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#missing_keys` | `missing_locale_forest(locales:, types:, base_locale:)`; to check or count keys, as the templates do, use its `empty?` and `key_count` (instead of `leaves.count`), and `.to_siblings` gives the old shape | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#unused_keys` | `unused_locale_forest(locales:, strict:)`, with `empty?`, `key_count` and `.to_siblings` as for `missing_keys` | `lib/i18n/tasks/unused_keys.rb` | v1.3.0 | next major |
| `BaseTask#inconsistent_interpolations` | `inconsistent_interpolations_locale_forest(locales:, base_locale:)`, with `empty?`, `key_count` and `.to_siblings` as for `missing_keys`. Unlike the old method's, the roots of `.to_siblings` do not carry `type: :inconsistent_interpolations` | `lib/i18n/tasks/interpolations.rb` | v1.3.0 | next major |
| `BaseTask#eq_base_keys` | `eq_base_locale_forest(locales:)`, with `empty?`, `key_count` and `.to_siblings` as for `missing_keys` | `lib/i18n/tasks/missing_keys.rb` | v1.3.0 | next major |
| `BaseTask#reserved_interpolations` | `reserved_interpolations_locale_forest(locales:)`, with `empty?`, `key_count` and `.to_siblings` as for `missing_keys`. Unlike the old method's, the roots of `.to_siblings` do not carry `type: :inconsistent_interpolations` | `lib/i18n/tasks/interpolations.rb` | v1.3.0 | next major |
| `BaseTask#plural_nodes` | `each_plural_group(tree) { \|path, node\| }`, which also gives the path of each group | `lib/i18n/tasks/plural_keys.rb` | Unreleased | next major |
| The `yandex` translation backend (`translation.backend: yandex`, `--backend yandex`) | another backend, e.g. `deepl`, `google` or `openai`. Yandex stopped issuing free API keys on 2020-05-27 and turned the existing ones off on 2020-08-15, and the `yandex-translator` gem has had no release since March 2020 | `lib/i18n/tasks/translators/yandex_translator.rb` | v1.3.0 | next major |
| The whitequark/parser scanner: Ruby and ERB files scanned without `search.mode` | `search.mode: "rails"`, or `"ruby"` without Rails. The keys found can differ: `i18n-tasks check-prism` lists them | `lib/i18n/tasks/scanners/ruby_scanner.rb` | Unreleased | 2.0 |
| `search.ast_matchers`, `I18n::Tasks.add_ast_matcher` and `search.receiver_messages` | nothing for the built-in matchers with `search.mode: "rails"`; otherwise a [Prism extension](skills/i18n-tasks-prism-extension/references/prism-extensions.md) with `match`, in `search.extensions` or added with `I18n::Tasks.add_extension` | `lib/i18n/tasks/scanners/ruby_scanner.rb` | Unreleased | 2.0 |
| `search.relative_roots` for Ruby and ERB files. Warned about only when it lists folders other than the default ones, in the app or in an engine | nothing for views, ViewComponents, controllers and mailers with `search.mode: "rails"`; otherwise a Prism extension with `scopes`. Slim, Haml and other files read with the regexp scanner still use it | `lib/i18n/tasks/scanners/ruby_scanner.rb` | Unreleased | 2.0 |
| `search.prism`, also as an option of a scanner in `search.scanners` | `search.mode`, with the same value: `"rails"` or `"ruby"`. `mode` wins when both are set | `lib/i18n/tasks/scanners/ruby_scanner.rb` | Unreleased | 2.0 |
| `i18n-tasks-skip-prism` comments | nothing: the file is scanned with Prism | `lib/i18n/tasks/scanners/ruby_scanner.rb` | Unreleased | 2.0 |

## To deprecate

Nothing at the moment. List here what should be deprecated but cannot warn yet, e.g. because templates that apps copied call it, with its replacement. Deprecate it in a minor release before a major one, and move it to the table above.

## Notes for the next major release

Specs that apps copied from `templates/rspec/i18n_spec.rb` or `templates/minitest/i18n_test.rb` before v1.3.0 call `missing_keys`, `unused_keys` and `inconsistent_interpolations`. [UPGRADING.md](UPGRADING.md) says how to update them. Proposed: keep these three methods as errors that say so, instead of `undefined method`.

The OpenAI translator stops sending `temperature: 0` that nobody asked for: it sends a temperature only when `translation.openai_temperature` is set or the reasoning effort is `none`. Models that always reason, such as `gpt-6.2-sol`, reject a temperature, so today `openai_model` alone is not enough to use them. `openai_temperature` stays. The "Upgrading" note tells people who set `openai_model` without a reasoning effort that `openai_temperature: 0` keeps the old requests; without it, the API's own default applies (1 at OpenAI), and translations may vary more between runs.

Removing the `yandex` backend also removes `translation.yandex_api_key`, the `YANDEX_API_KEY` environment variable and `yandex-translator` in the Gemfile.

Removing the whitequark/parser scanner also removes `AstMatchers`, `RubyAstCallFinder`, `LocalRubyParser`, `RubyParserFactory`, the `parser` and `ast` gems, and `check-prism`, which compares the two scanners. Stop with an error when `search.ast_matchers` or `search.receiver_messages` is still set: ignoring them could make used keys look unused, and `remove-unused` would delete them. `search.relative_roots` stays for the regexp scanner.

`search.mode` then defaults to `"rails"`, without checking whether the project has Rails: a wrong guess could make used keys look unused. Stop with an error that names `mode` when `search.prism` is still set, or a project on `prism: "ruby"` would switch to the Rails mode.

Proposed: warn once when Prism cannot resolve a relative key, e.g. in a cell or a controller concern. It is skipped silently today, while the parser scanner stops with an error.

When you add a `warn_deprecated` or `warn_deprecated_method` call, add a row here; `spec/deprecations_doc_spec.rb` checks that each call has one. If users must act on it, add a step to [UPGRADING.md](UPGRADING.md), which the gem includes. When releasing, replace "Unreleased" with the version. When releasing a major version, remove what the table lists and its rows. What "To deprecate" lists is removed only in a major release after one that has printed its warning.
