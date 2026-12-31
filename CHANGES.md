## Unreleased

### Highlights

- i18n-tasks 2.0 removes everything that 1.4 warns about. Upgrade to 1.4 first: a project without `[DEPRECATED]` warnings there needs few or no changes. [UPGRADING.md](https://github.com/glebm/i18n-tasks/blob/main/UPGRADING.md#from-14-to-20) lists them. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- Ruby and ERB files are scanned with Prism only, and `search.mode` is `"rails"` unless you set it.

### Upgrading

- If you do not set `search.mode` yet, stay on 1.4 until you have followed [UPGRADING.md](https://github.com/glebm/i18n-tasks/blob/main/UPGRADING.md#from-14-to-20): keys your app uses can become unused. `remove-unused` stops with an error until `mode` is set, so that it cannot delete them. Without Rails, set `mode: "ruby"`. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- Commands that scan the source stop with an error if the config still has `search.prism`, `ast_matchers`, `receiver_messages`, `scanner`, `include`, `ignore_lines` or `exclude_method_name_paths`, or `relative_roots` at the top level, or calls `I18n::Tasks.add_ast_matcher`. The error says what to use instead. [#926](https://github.com/glebm/i18n-tasks/pull/926)
  - They also stop if `search.relative_roots` lists a folder of your own, such as `app/cells`, or `search.relative_exclude_method_name_paths` is set, and `search.mode` is not: Prism does not read these settings, and relative keys in such folders need an extension now. Set `mode` once you have followed the steps.
- If `spec/i18n_spec.rb` or `test/i18n_test.rb` calls `missing_keys`, `unused_keys` or `inconsistent_interpolations`, it fails with an error that names the replacement. Copy the template again. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- If you set `openai_model` to anything but `gpt-6-luna`, without `openai_reasoning_effort`, set `openai_temperature: 0` to keep the requests as they were. Without it, the API's own default applies, which is 1 at OpenAI, and translations may vary more between runs. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- If you translate with DeepL, use `deepl-rb` 4.x, and map the target locales `en` and `pt` to a variant such as `en-US` in `deepl_locale_aliases`. Both now stop with an error. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- If you translate with Google and set `translation.api_key`, rename it to `google_translate_api_key`. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- If your own code uses the `parser` or `ast` gem, add it to your `Gemfile`: i18n-tasks no longer installs them. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- With `search.mode: "rails"`, the default, `missing` may report error messages of your models that have no translation, which can fail your i18n spec. Translate them, or add them to `ignore_missing`. See _Added_. [#826](https://github.com/glebm/i18n-tasks/pull/826)
  - i18n-tasks does not know the custom acronyms of your app (`inflect.acronym "OAuth"`). If a model's name has one, such as `OAuthApp`, add its error messages to `ignore_missing` as `missing` lists them (`o_auth_app`), and to `ignore_unused` as your locale files have them (`oauth_app`): `remove-unused` would delete texts that Rails uses, as it did before.
- `missing` may report date and time formats that no locale file has, such as `time.formats.compact` for `l(date, format: :compact)`. Add the format, under `date.formats` instead if your code formats a date: `add-missing` only adds the one for times, and `missing` is silent once either exists. If a gem provides the format, add the key to `ignore_missing`. See _Added_. [#932](https://github.com/glebm/i18n-tasks/pull/932)

### Added

- Date and time formats are found in `l`, `localize` and `time_tag` calls, e.g. `l(post.created_at, format: :compact)`, in all scanned files. `unused` counts both `time.formats.compact` and `date.formats.compact` as used, and `missing` reports the format if a locale has neither. [#932](https://github.com/glebm/i18n-tasks/pull/932)
  - `missing` does not report `default`, `short` and `long`, which Rails and rails-i18n provide.
  - Formats in a variable still need an `i18n-tasks-use` comment.
- `search.mode: "rails"`: symbol messages in model validations and `errors.add` are now found, e.g. `validates :subject, uniqueness: {message: :is_already_muted}` and `errors.add(:base, :custom_error)`. Each one counts as found and used under any key of Rails' lookup chain: `activerecord.errors.models.<model>.attributes.<attribute>.<message>`, `activerecord.errors.models.<model>.<message>` (also for each STI parent and subclass), `activerecord.errors.messages.<message>`, `errors.attributes.<attribute>.<message>` and `errors.messages.<message>`. String messages, Rails' own message types such as `:blank`, and `record.errors.add` in validator classes, where the model is unknown, are skipped. [#599](https://github.com/glebm/i18n-tasks/issues/599) [#321](https://github.com/glebm/i18n-tasks/issues/321)
  - Not found yet: messages of Active Model classes (`activemodel.errors`), in concerns, in `with_options`, and for attributes given as a splat (`validates(*NAMES, ...)`). `unused` still reports their texts, and a model's own texts for Rails' message types, such as `activerecord.errors.models.user.attributes.email.blank`, so keep them in `ignore_unused`.

### Changed

- `unused` and `remove-unused` leave alone the date and time keys that I18n and Rails read on their own: `date.month_names` and the other names of days and months, `date.order`, `time.am`, `time.pm`, the `default` and `long` formats, and `datetime.distance_in_words`, `datetime.prompts` and `datetime.relative`. You can remove them from `ignore_unused`. This cannot be turned off. [#932](https://github.com/glebm/i18n-tasks/pull/932)
- `remove-unused` stops with an error if `search.mode` is not set. The config template sets it. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- `search.mode` defaults to `"rails"`. The scanner based on whitequark/parser is gone, with `check-prism`, `add_ast_matcher`, `RubyAstScanner`, `PrismScanner` and `i18n-tasks-skip-prism` comments. `search.relative_roots` applies only to files that are not Ruby or ERB. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- `PrismExtensions`, the extension format of 1.3, is gone: use `Extensions`. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- `translate-missing --backend=openai` sends a temperature only if `openai_temperature` is set or the reasoning effort is `none`, so that models that always reason work with `openai_model` alone. See _Upgrading_. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- The `yandex` backend is gone. Yandex turned off its free API in 2020. [#926](https://github.com/glebm/i18n-tasks/pull/926)
- The `BaseTask` methods that 1.3 and 1.4 deprecated are gone. [#926](https://github.com/glebm/i18n-tasks/pull/926)

## v1.4.0

### Highlights

- `remove-unused` no longer deletes plural groups that your app reads by one form, such as `t("cats.one")`. [#894](https://github.com/glebm/i18n-tasks/pull/894)
- `translate-missing` with OpenAI uses `gpt-6-luna` by default, as `gpt-4o-mini` shuts down on January 14, 2027, and tells the model where each text is used. See _Upgrading_.
- `translate-missing` works with `deepl-rb` 4.x, and with any other service or tool through a class of your own.
- i18n-tasks 2.0 will scan Ruby and ERB files with Prism only. This release warns if your project has to change, and [UPGRADING.md](https://github.com/glebm/i18n-tasks/blob/main/UPGRADING.md) has the steps.

### Upgrading

- If your `openai_system_prompt`, `openai_locale_prompts` or `watsonx_system_prompt` mentions `X__0`, change it to `%%{name}`: the AI backends now get the interpolations as they are. A `watsonx_system_prompt` must tell the model to keep them; for OpenAI, `i18n-tasks` adds that. [#915](https://github.com/glebm/i18n-tasks/pull/915)
- If your `ignore_missing` lists keys per locale, `missing` may report plural groups that only another locale's list ignores. Translate the missing forms, or ignore the group under each locale or `all`. [#832](https://github.com/glebm/i18n-tasks/pull/832)
- Support for `deepl-rb` 3.x is deprecated and will be removed in the next major release. Upgrade to `deepl-rb` 4.x and remove `deepl_version`, which has no effect with 4.x and warns when set. With `deepl-rb` 4.x, unknown `deepl_options` raise `ArgumentError`; send options the gem does not model through `extra_body_parameters`. [#818](https://github.com/glebm/i18n-tasks/issues/818)
- OpenAI shuts down `gpt-4o-mini` on [January 14, 2027](https://developers.openai.com/api/docs/deprecations). If you set `openai_model` or `OPENAI_MODEL` to it, or to another model on that page, switch to `gpt-6-luna` or remove the setting. [#912](https://github.com/glebm/i18n-tasks/pull/912)
  - If you also set `openai_reasoning_effort: minimal`, change it: `gpt-6-luna` supports `none`, `low`, `medium`, `high`, `xhigh` and `max`.
  - If you send requests to Azure or another OpenAI-compatible host without setting `openai_model`, set it to the model you use there. On Azure the deployment picks the model, but the default now also sends `reasoning_effort: none`, which older models reject.
- i18n-tasks 2.0 will scan Ruby and ERB files with Prism only. If you see a deprecation warning about it, follow [UPGRADING.md](https://github.com/glebm/i18n-tasks/blob/main/UPGRADING.md) to set `search.mode`. Do not run `remove-unused` before you have compared the reports as it says: keys your app uses can become unused. [#898](https://github.com/glebm/i18n-tasks/pull/898)
- If you set `search.prism` to `"rails"` or `"ruby"`, rename it to `search.mode`. For other values, see step 2 of [UPGRADING.md](https://github.com/glebm/i18n-tasks/blob/main/UPGRADING.md). i18n-tasks 2.0 will remove `prism`. [#898](https://github.com/glebm/i18n-tasks/pull/898)
- If you wrote a Prism extension for 1.3 (`search.extensions`), it keeps working, but prints a deprecation warning. Change `PrismExtensions` to `Extensions` in its superclass, and if it has a `match` method, [port that](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/references/prism-extensions.md#porting-from-prismextensions). i18n-tasks 2.0 will remove `PrismExtensions`. [#918](https://github.com/glebm/i18n-tasks/pull/918)
- If you followed the 1.3 README and put a Prism extension in `lib/i18n_tasks/`, move it to `config/i18n_tasks/` and update the `require` in the config, or add `i18n_tasks` to `config.autoload_lib(ignore: ...)`. Rails apps that use `autoload_lib` load everything in `lib/` in production, where they crash at boot if i18n-tasks is not installed. [#919](https://github.com/glebm/i18n-tasks/pull/919)
- Known issue: with Prism on (`search.mode` or `search.prism`), `add-missing` can replace existing translations if you use [reference keys](https://github.com/glebm/i18n-tasks/blob/main/README.md#reference-keys). 1.3.0 has it too, and a fix is planned for 2.0. The whitequark/parser scanner is not affected. Before you run `add-missing`, check for these two cases. [#925](https://github.com/glebm/i18n-tasks/pull/925)
  - Your code reads a key below a reference, such as `t("alias.title")` with `alias: :section`. `missing` lists `alias` and `section.title` although they exist, and `add-missing` replaces both. Add `alias.*` to `ignore_missing`: `missing` still finds a `section.title` that a locale lacks.
  - Another locale has a reference that the base locale lacks. `add-missing` replaces the base locale's text of its target. Add the reference to the base locale first.

### Added

- `translation.backend` can name a class of your own, so that `translate-missing` works with any service or tool. See [Your own backend](https://github.com/glebm/i18n-tasks/blob/main/README.md#your-own-backend). [#917](https://github.com/glebm/i18n-tasks/pull/917)
- `search.mode: "rails"` or `"ruby"` scans Ruby and ERB files with Prism. It replaces `search.prism`, which still works, but is deprecated. [#898](https://github.com/glebm/i18n-tasks/pull/898)
- Prism: extensions can subclass `I18n::Tasks::Scanners::Extensions::Extension` or `TranslationMethod`. Their `match` gets a call with a `name`, `receiver`, `arguments` and `keywords`, instead of a Prism node that a new version of Prism could change. The classes in `PrismExtensions` still work, but are deprecated: see _Upgrading_. [#918](https://github.com/glebm/i18n-tasks/pull/918)

### Changed

- `translate-missing --backend=openai` uses `gpt-6-luna` by default instead of `gpt-4o-mini`, which OpenAI shuts down on January 14, 2027. See _Upgrading_. [#912](https://github.com/glebm/i18n-tasks/pull/912)
  - `openai_reasoning_effort` defaults to `none` for `gpt-6-luna`, which otherwise rejects the temperature. Nothing changes for other models.
- `missing` no longer reports explicit `0` and `1` plural forms (`cats.0`), and `prune` no longer removes them, if the other locale has the plural group. [#901](https://github.com/glebm/i18n-tasks/pull/901)
  - `missing` may now report other forms of such a group, such as `few` and `many` in Russian: a missing `0` or `1` used to hide them.
- `BaseTask#plural_nodes` is deprecated: use `each_plural_group`. [#899](https://github.com/glebm/i18n-tasks/pull/899)
- `translate-missing --backend=openai` sends each text's key along, such as `orders.status.open`, so that the model knows where a short text like "Open" is used. [#915](https://github.com/glebm/i18n-tasks/pull/915)
- `translate-missing` with `openai` or `watsonx` sends interpolations as they are, such as `%{count} items` instead of `X__0 items`. Run `i18n-tasks check-consistent-interpolations` afterwards to find any that the model changed; it does not check the texts of array values. [#915](https://github.com/glebm/i18n-tasks/pull/915)
- Commands that scan the source warn once when they use the whitequark/parser scanner, or when `search.ast_matchers`, `search.receiver_messages`, extra `search.relative_roots` or an `i18n-tasks-skip-prism` comment needs it. The keys found do not change. [#898](https://github.com/glebm/i18n-tasks/pull/898)
- The config template sets `search.mode: "rails"`, so new projects use Prism. [#898](https://github.com/glebm/i18n-tasks/pull/898)

### Fixed

- `unused` and `remove-unused` no longer report or remove some keys that are in use: plural groups read by one form (`t("cats.one")`) or the rest of a section also read as a whole. [#894](https://github.com/glebm/i18n-tasks/pull/894)
- `ignore_missing` can ignore a single plural form, such as `pl: ["*.other"]`: `missing` still reports the other missing forms. One locale's ignores no longer hide missing plural forms in other locales. See _Upgrading_. [#600](https://github.com/glebm/i18n-tasks/issues/600) [#705](https://github.com/glebm/i18n-tasks/issues/705)
- `add-missing -v` and `tree-set-value` keep `%{key}`, `%{human_key}` and the other placeholder names in the values they insert, instead of replacing them too: `TRME %{value}` on `Press %{key}` gives `TRME Press %{key}`. [#903](https://github.com/glebm/i18n-tasks/pull/903)
- Prism: relative keys in a controller method that an action or a `before_action` only calls through other methods are found, so `unused` and `remove-unused` no longer report or remove them. `missing` may report such keys that have no translation. [#907](https://github.com/glebm/i18n-tasks/pull/907) [#908](https://github.com/glebm/i18n-tasks/pull/908)
  - Every method in `before_action :load_event, :authorize` is followed, not only the first.
- Prism: `missing` no longer lists one missing translation twice when code can read it from several keys, e.g. `User.human_attribute_name(:nick)` with only `attributes.nick` in the base locale. The other locales miss only `attributes.nick`, not also `activerecord.attributes.user.nick`. `add-missing` no longer adds the second key, whose placeholder hid a later translation of the first. [#910](https://github.com/glebm/i18n-tasks/pull/910)
  - With `link: :target` in the base locale, `add-missing` no longer replaces the translation of `target` in a locale that lacks `link`.
- `translate-missing --backend=openai` sends the same system prompt with every batch of 50 texts, instead of adding the JSON instruction once more each time. [#914](https://github.com/glebm/i18n-tasks/pull/914)
- `translate-missing` with Google Translate works with the deprecated `translation.api_key` setting, instead of skipping every key with an `undefined local variable or method` error. Rename the setting to `translation.google_translate_api_key`. [#905](https://github.com/glebm/i18n-tasks/pull/905)
- Prism: `unused` and `remove-unused` no longer report or remove keys used in these places. `missing` may report such keys that have no translation. [#927](https://github.com/glebm/i18n-tasks/pull/927)
  - `i18n-tasks-use` comments with a note (`# i18n-tasks-use t("a") # why`), several calls (`t("a") t("b")`) or, with `strict: false`, a dynamic key.
  - The arguments and block of `mail` without `subject:`, and the arguments of `default_i18n_subject`, `human_attribute_name` and `model_name.human`, such as `default: t("unknown")`.
  - Relative keys in classes with an acronym in their name, such as `OAuthController` in `oauth_controller.rb`: `oauth.show.title`, or `o_auth.show.title` if only the autoloader knows the acronym.
  - With `strict: false`, dynamic relative keys in a controller that Rails finds without the action: `users.a.title` for `t(".#{x}.title")` in `UsersController#show`.
  - Relative keys in mailers with another name than `*Mailer`, such as `class Notifier < ApplicationMailer`, or any class in `app/mailers`.
- Prism: `human` called on something other than `model_name`, such as `"x".human`, no longer stops the scan with an `undefined method 'name'` error. [#927](https://github.com/glebm/i18n-tasks/pull/927)
- Commands that look for used keys, such as `unused` and `missing`, warn about "Conflicting references" when a reference key (`link: :target`) points to different keys in different locales. The warning existed but was never printed. Only the last locale's target counts as used, so check it before you run `remove-unused`. [#906](https://github.com/glebm/i18n-tasks/pull/906)
  - The "Self-referencing key" warning names the right locale when one file holds several.
- `translate-missing --backend=deepl` works with `deepl-rb` 4.x: the DeepL translator uses `DeepL::Client` when the gem provides `list_glossaries`, and keeps the module API for 3.x. [#818](https://github.com/glebm/i18n-tasks/issues/818)
  - Using the `deepl-rb` 3.x module API warns once that it is deprecated and will be removed in the next major release.
  - `deepl_version` applies to `deepl-rb` 3.x only and warns once when set with 4.x, which has no API version setting.
  - `deepl_glossary_ids` lookup matches DeepL's lowercase glossary language codes, including locale aliases.
  - With `deepl-rb` 4.x, `DEEPL_SERVER_URL` is used when `deepl_host` is blank, requests time out after 60 seconds per attempt as on 3.x, and `deepl_options: {glossary_id: ...}` is mapped to the `glossary` option.
- `translate-missing` translates lists whose items have several texts, such as a FAQ with a `question` and an `answer` per item, instead of failing with "You can't set the item's current value to be greater than the total". The progress bar now counts texts, so it reaches 100%. [#923](https://github.com/glebm/i18n-tasks/pull/923)
- Prism: i18n-tasks requires `prism` 1.3 or later. With an older version, the Prism scanner failed with "undefined method 'comments'". If your `Gemfile.lock` has an older one, `bundle update i18n-tasks` updates it too. [#924](https://github.com/glebm/i18n-tasks/pull/924)
- `check-prism` uses the `rails` mode in Rails apps that don't list the `rails` gem. [#898](https://github.com/glebm/i18n-tasks/pull/898)

### Performance

- `normalize`, `check-normalized`, `mv`, `cp` and `rm` are faster on projects with many locale files. [#896](https://github.com/glebm/i18n-tasks/pull/896)
- Most commands use less memory on projects with many locale files, `mv` the most. [#900](https://github.com/glebm/i18n-tasks/pull/900)

## v1.3.0

### Highlights

- Fixes a v1.2.0 regression that wrote every locale into each file when `data.read` paths lack `%{locale}`. See _Upgrading_. [#813](https://github.com/glebm/i18n-tasks/issues/813)
- Every command handles keys with a dot in a segment (`"a.b"`) or a blank segment (`nested.`) as themselves, not as a nested key or their parent.
- Prism, opt-in with `search.prism`: `search.extensions` finds the keys of your own translation helpers, `search.strict: false` is supported, and several crashes and wrong keys in controllers are fixed. The default scanner is unchanged.
- `mv`, `cp`, `rm`, `unused` and `missing` are much faster on large projects, and they and `add-missing` use less memory.
- `i18n-tasks config` no longer prints API keys. [#872](https://github.com/glebm/i18n-tasks/pull/872)

### Upgrading

- If your `data.read` paths lack `%{locale}`, check your locale files: v1.2.0 and v1.2.1 could write every locale into each of them. This release stops that, but cannot tell copies already written from real content. Restore those files from version control. [#813](https://github.com/glebm/i18n-tasks/issues/813)
- If your base locale has keys with a dot in a segment (`"a.b"`) or a blank segment (`nested.`), check what `translate-missing` wrote for them before: it could write `"a.b"` over the translation of `a: {b: }`, write the translation of `nested.` as the value of `nested` itself, or leave it out. [#855](https://github.com/glebm/i18n-tasks/pull/855)
- If you look keys up with a custom `separator:` or set `I18n.default_separator`, add the keys with a dot in a segment to `ignore_unused`: `unused` now reports them, and `remove-unused` would remove them. [#848](https://github.com/glebm/i18n-tasks/pull/848)
- If your app has a `spec/i18n_spec.rb` or `test/i18n_test.rb` copied from an i18n-tasks template before this release, copy it again with `cp $(bundle exec i18n-tasks gem-path)/templates/rspec/i18n_spec.rb spec/` (or `templates/minitest/i18n_test.rb` to `test/`). The old one keeps working, but prints deprecation warnings, and the methods it calls will be removed in the next major release. To keep your own changes to the file, rename the calls in it instead: `missing_keys` to `missing_locale_forest`, `unused_keys` to `unused_locale_forest`, `inconsistent_interpolations` to `inconsistent_interpolations_locale_forest`, and `leaves.count` on their results to `key_count`. Specs of your own that call `eq_base_keys` or `reserved_interpolations` use `eq_base_locale_forest` and `reserved_interpolations_locale_forest`. [#890](https://github.com/glebm/i18n-tasks/pull/890)
- If you translate with `backend: yandex`, switch to another backend, such as `deepl`, `google` or `openai`. Yandex will be removed in the next major release. [#890](https://github.com/glebm/i18n-tasks/pull/890)

### Added

- Every command warns about locale files whose top-level key is not the locale they were read for, e.g. a `pt.yml` that starts with `en:`. Their keys are not used for that locale, which used to happen silently. [#835](https://github.com/glebm/i18n-tasks/pull/835)
  - Only files found through a `data.read` path with `%{locale}` are checked, and one warning is printed per locale.
- Prism: Supports `search.strict: false`. Dynamic keys of `t` and `translate` calls are found as with the legacy scanner instead of being skipped and their keys reported as unused, e.g. `t("category.#{key}.title")` gives `category.#{key}.title`, and `I18n.t(:subject, scope: ["devise.mailer", action_name])` gives `devise.mailer.#{action_name}.subject`. [#827](https://github.com/glebm/i18n-tasks/pull/827)
  - `human_attribute_name` and `model_name.human` still only use static arguments.
- Prism: `search.extensions` lists classes that extend the Prism scanner: `match` finds the keys of your own translation methods and helpers, and `scopes` resolves relative keys, e.g. in cells. The context `match` gets resolves models like the Rails rules do (`model_key`, `model_ancestors`, `model_includes`), e.g. for the `activemodel` keys of AttrJson models ([#738](https://github.com/glebm/i18n-tasks/issues/738)). See [Prism extensions](https://github.com/glebm/i18n-tasks/blob/main/README.md#prism-extensions) and [the Prism extensions reference](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/references/prism-extensions.md). [#880](https://github.com/glebm/i18n-tasks/pull/880) [#886](https://github.com/glebm/i18n-tasks/pull/886) [#887](https://github.com/glebm/i18n-tasks/pull/887)
- Prism: `human_attribute_name` and `model_name.human` of Active Model classes use `activemodel` keys, as Rails does, instead of `activerecord` ones: a class that includes `ActiveModel::Model`, `ActiveModel::API` or `ActiveModel::Validations`, or extends `ActiveModel::Translation`, or a subclass of one, and that is not an Active Record model. `SignupForm.human_attribute_name(:email)` gives `activemodel.attributes.signup_form.email`, and a subclass also looks the key up under its Active Model superclasses. [#738](https://github.com/glebm/i18n-tasks/issues/738) [#892](https://github.com/glebm/i18n-tasks/pull/892)
  - The class and its superclasses must be defined in the scanned files, and include the module themselves: a module of your own that includes `ActiveModel::Model` is not followed.
- [skills/i18n-tasks-prism-extension](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/SKILL.md) is an agent skill for writing, porting and checking a Prism extension. Claude Code installs it from the repository's plugin marketplace: `/plugin marketplace add glebm/i18n-tasks`, then `/plugin install i18n-tasks@i18n-tasks`. [#884](https://github.com/glebm/i18n-tasks/pull/884)

### Changed

- `i18n-tasks config` and `inspect` on a task print `<redacted>` in place of API keys, e.g. `google_translate_api_key` read from the environment, so that they don't end up in logs or CI output. This covers any config key ending in `api_key`, `auth_key`, `token`, `secret` or `password`. The translators still get the real keys. [#872](https://github.com/glebm/i18n-tasks/pull/872)
- Some `BaseTask` methods that nothing in i18n-tasks calls any more warn once when called and will be removed in the next major release: `data_forest`, `locale_key_missing?`, `missing_diff_forest`, `missing_used_forest`, `missing_plural_forest`, `prunable_keys`, `missing_diff_tree`, `missing_used_tree` and `equal_values_tree`. [DEPRECATIONS.md](https://github.com/glebm/i18n-tasks/blob/main/DEPRECATIONS.md) gives the replacement for each. [#849](https://github.com/glebm/i18n-tasks/pull/849) [#857](https://github.com/glebm/i18n-tasks/pull/857) [#859](https://github.com/glebm/i18n-tasks/pull/859)
- `missing` looks the keys used in the source up in the locale data directly. Custom code that overrides `BaseTask#key_value?`, `#external_key?` or `#locale_key_missing?` no longer changes what `missing` reports. [#857](https://github.com/glebm/i18n-tasks/pull/857)
- `mv`, `cp` and `rm` no longer rewrite a file that holds only a locale key without a value (e.g. `am:`), which they used to rewrite with a `---` line. [#845](https://github.com/glebm/i18n-tasks/pull/845)
- The generated `spec/i18n_spec.rb` and `test/i18n_test.rb` templates call `missing_locale_forest`, `unused_locale_forest` and `inconsistent_interpolations_locale_forest`. Specs copied from the old templates keep working, but print deprecation warnings: see _Upgrading_. [#862](https://github.com/glebm/i18n-tasks/pull/862) [#890](https://github.com/glebm/i18n-tasks/pull/890)
  - `missing_keys`, `unused_keys`, `inconsistent_interpolations`, `eq_base_keys` and `reserved_interpolations` warn once when called and will be removed in the next major release. Each has a `_locale_forest` replacement that finds the same keys, e.g. `missing_locale_forest`; check it with `empty?` and `key_count`, or call `to_siblings` on it for the old shape. [DEPRECATIONS.md](https://github.com/glebm/i18n-tasks/blob/main/DEPRECATIONS.md) lists them.
- Prism: `missing` no longer reports a plural group that lacks plural forms in the base locale too, when the source only reads it without `count:`, e.g. `sizes: {one: "Small", two: "Large"}` read as `t("sizes")` or `t("sizes.one")`. A group that any call uses or may use with `count:` is still reported, including through `default: :key`, `helpers.t`, `send(:t, …)`, Array keys and dynamic keys with some static text. Calls the scanners cannot read, such as `t(key, count: n)`, are not seen: a magic comment can name the key. Set `search.plural_usage: false` to report every group. See [Plural keys](https://github.com/glebm/i18n-tasks/blob/main/README.md#plural-keys). [#723](https://github.com/glebm/i18n-tasks/pull/723)
  - With `search.strict: false`, `"#@kind"` is read as `#{@kind}`.
  - `human_attribute_name(:name, count: n)` is read like `human_attribute_name(:name)`, so its key is used: `find` lists it, `missing` checks it, and `unused` no longer reports it. Other options, e.g. `default:`, still leave the call out.
- The `yandex` translation backend warns that it is deprecated, and will be removed in the next major release. Yandex stopped its free Translate API in 2020, and the `yandex-translator` gem it needs has had no release since. [#890](https://github.com/glebm/i18n-tasks/pull/890)

### Fixed

- With `search.strict: false`, a dynamic key with multibyte characters before an interpolation, e.g. `t("категория.#{key}.title")`, keeps the part after the interpolation, so matching keys are no longer reported as unused. Dynamic keys are split without `StringScanner`, and i18n-tasks no longer requires `strscan`. [#875](https://github.com/glebm/i18n-tasks/pull/875)
- Locale files read through `data.read` paths without `%{locale}`, or holding several locales: [#813](https://github.com/glebm/i18n-tasks/issues/813) [#588](https://github.com/glebm/i18n-tasks/issues/588) [#834](https://github.com/glebm/i18n-tasks/pull/834)
  - `normalize` and other commands no longer write every locale into each file, a regression in v1.2.0.
  - Writing a locale keeps the other locales of a file that holds several, such as an `all.yml`, `en-GB` keys in `en.yml`, or files named without a locale. v1.1 could drop them.
  - `rm` and `mv` remove the last key of a locale from its files, and delete a file left empty.
  - `missing`, `add-missing`, `translate-missing`, `prune` and `eq-base` compare each locale with its own keys only, not with the keys of every locale in the same files.
- Keys with a dot in a segment (`"a.b"`) or a blank segment (`nested.`) are found and changed as themselves, not as the nested key `a: {b: }` or as their parent: [#838](https://github.com/glebm/i18n-tasks/pull/838) [#843](https://github.com/glebm/i18n-tasks/pull/843) [#848](https://github.com/glebm/i18n-tasks/pull/848) [#854](https://github.com/glebm/i18n-tasks/pull/854) [#855](https://github.com/glebm/i18n-tasks/pull/855)
  - `missing` finds such keys and their plural groups in the other locales, and reports them under their own key.
  - `unused` compares used keys segment by segment, as I18n does: `t("a.b")` no longer counts `"a.b": x` as used, and `t("nested")` counts `nested: {"": x}` as used. It also finds the plural forms of such groups.
  - `eq-base` and `check-consistent-interpolations` compare such a key with the same key in the base locale.
  - `prune` removes such a key when the base locale does not have it.
  - `remove-unused` and `data-remove` remove a blank key only, not its parent; a blank top-level key used to take the whole locale with it.
  - `translate-missing` and `tree-translate` write such keys back as they are.
  - `-f keys` input reads a key that ends in a dot as the blank key under its parent, as `-f keys` prints it, so `unused -f keys | data-remove -f keys` removes `en.nested.` instead of all of `nested`.
  - `data-remove` no longer removes a key's parent for an input key that ends in a dot (`{"en": {"common.": 1}}` removed all of `common`, and `en.` the whole `en.yml`), and skips a null key (`en: {~: x}`) instead of crashing.
  - A blank top-level key (`en: {"": x}`) no longer crashes `missing`, and is no longer ignored by every check when no `ignore` patterns are configured.
- Prism: [#819](https://github.com/glebm/i18n-tasks/pull/819) [#809](https://github.com/glebm/i18n-tasks/pull/809) [#740](https://github.com/glebm/i18n-tasks/issues/740) [#739](https://github.com/glebm/i18n-tasks/issues/739) [#874](https://github.com/glebm/i18n-tasks/pull/874) [#878](https://github.com/glebm/i18n-tasks/pull/878)
  - Relative keys in the views and component templates of a Rails engine resolve from the path under its `app/views/` or `app/components/`, as in Rails: `t(".title")` in `decidim-admin/app/views/decidim/admin/users/index.html.erb` uses `decidim.admin.users.index.title` instead of `decidim-admin.decidim.admin.users.index.title`. Everything up to and including the last `app/views/` (or `app/components/`) in the path is left out. On Decidim this resolves about 1,340 keys that were reported missing, and the same keys as unused. A search path written as `./app/` no longer gives keys with a leading dot, and a folder such as `webapp/views/` is no longer read as a Rails view folder.
  - A ViewComponent sidecar template, e.g. `app/components/blog/card_component/card_component.html.erb`, uses the scope of its component, `blog.card_component`, as ViewComponent does, instead of `blog.card_component.card_component`.
  - `add-missing` writes the text of a literal `default:` as the value, as the parser scanner does, in Ruby and ERB files: `t("users.abs", default: "Hello there")` adds `Hello there` instead of `Abs`, and `default: {one: "One", other: "Many"}` adds those plural forms. A Symbol or Array `default:` is not written, as Rails looks those up as keys.
  - No longer crashes on a `before_action` whose callback is an object or a class (`before_action AuthFilter.new`): it is skipped.
  - No longer crashes on a `before_action` whose `only:` or `except:` is not a literal (`only: ACTIONS`): it applies to every action, as does one whose list holds a method call (`only: [:create, some_call]`).
  - `only:` and `except:` match whole action names (`only: :create` no longer applies to `eat`), `only: []` applies to no action, and `only:` with `except:` applies to the `only:` actions minus the `except:` ones.
  - `private :name` and `private def name` make only that method private. `protected` methods are not actions either, `public` makes the methods after it actions again, and `private` inside a method no longer affects the class.
  - Keys found through a `before_action`, a method called from an action, or an `i18n-tasks-use` comment keep their fallback keys, e.g. `attributes.title` for `Event.human_attribute_name(:title)`. In `prism: "rails"` mode, `i18n-tasks-use` comments understand Rails calls such as `human_attribute_name`.
  - Finds translation calls in the arguments of `translate` on other receivers, e.g. `Service.translate(t(".key"))`.
  - An argument that cannot be read statically no longer shifts the arguments after it: `t(key_for(record), "text")` no longer reads `"text"` as the key. `model_name.human` with such a count uses the plural `other` key.
  - `human_attribute_name` produces a key only when called on a model constant, as in the legacy scanner: `@cable.class.human_attribute_name(:category)` no longer gives `activerecord.attributes.class.category`.
  - A relative key in a controller falls back to the controller's scope only, as in Rails: `t(".created")` in `Admin::EventsController#create` may use `admin.events.create.created` or `admin.events.created`, no longer `admin.created`. [#881](https://github.com/glebm/i18n-tasks/pull/881)
  - Relative keys in a controller, mailer or ViewComponent class inside a compact module use the whole module name, as Rails's `controller_path` and ViewComponent do: `t(".created")` in `EventsController#create` inside `module Decidim::Admin` uses `decidim.admin.events.create.created` instead of `admin.events.create.created`. [#881](https://github.com/glebm/i18n-tasks/pull/881)
  - `human_attribute_name` and `model_name.human` inside a model in a compact module use the whole module name, as Rails's `model_name.i18n_key` does: `self.class.human_attribute_name(:title)` in `Book` inside `module Shop::Admin` uses `activerecord.attributes.shop/admin/book.title` instead of `activerecord.attributes.admin/book.title`. [#881](https://github.com/glebm/i18n-tasks/pull/881)
  - Relative keys in private methods of ViewComponent classes are found, as ViewComponent resolves them in any method: `t(".label")` in a private method of `Blog::CardComponent` uses `blog.card_component.label`. [#881](https://github.com/glebm/i18n-tasks/pull/881)
  - `human_attribute_name` and `model_name.human` follow single-table inheritance chains, stopping before abstract and framework base classes. `unused` treats the keys matched this way as used.
- The pattern scanner, used for HAML, Slim and other files that are not Ruby or ERB, reads more `scope:` arguments: [#889](https://github.com/glebm/i18n-tasks/pull/889)
  - A `scope:` before a closing brace, as in `{ |x| t :name, scope: :a }` or `#{t :name, scope: :a}`, gives `a.name`. The call used to be skipped.
  - A `scope:` followed by a carriage return or a tab, e.g. in a file with Windows line endings, is read. The call used to be skipped.
  - A translate call inside a scope, as in `t("a", scope: t("b"))`, is found, so `b` is no longer reported as unused.
- `missing`, `unused`, `find` and `health` no longer warn that a key "was a leaf, now has children" about their own reports: when a reference resolves to keys under a key used in the source, or when a key is missing as used and keys under it are missing from the base locale. They still warn about such keys in the locale data. A key used as a whole (`t("group")`) still does not count as covering the keys under it: `unused` may report them, as before. [#852](https://github.com/glebm/i18n-tasks/pull/852) [#856](https://github.com/glebm/i18n-tasks/pull/856)
- `mv` and `cp` refuse an empty target key, or one that becomes empty once its `\1` groups are filled in, and change nothing. `mv a ''` used to remove the keys, and `mv a '\1'` crashed. Use `rm` to remove keys. [#852](https://github.com/glebm/i18n-tasks/pull/852)
- Command output and checks: [#868](https://github.com/glebm/i18n-tasks/pull/868) [#870](https://github.com/glebm/i18n-tasks/pull/870) [#811](https://github.com/glebm/i18n-tasks/issues/811) [#837](https://github.com/glebm/i18n-tasks/pull/837) [#834](https://github.com/glebm/i18n-tasks/pull/834)
  - `prune` names only the locales it prunes, e.g. "1 key pruned from de" instead of "en, de", and prints that keys were pruned after removing them. With only the base locale, it no longer prints `Pruning keys in  that are not present in en`.
  - `remove-unused` prints the table of unused keys once instead of twice. With `-f` set to another format than the terminal table, it still prints the removed keys in that format.
  - `unused` no longer lists a locale whose file has no keys (e.g. an `am-ET.yml` holding only `am:`) as an unused key named after the locale.
  - `check-reserved-interpolations` only checks the locales given on the command line.
  - `check-consistent-interpolations` lets a plural form that the base locale lacks, and that is used for at most one count, drop a variable that not every base form has: e.g. an Arabic `two` ("twice") without `%{friendly_count}`, like the English `one`.
- Tree API, as used from custom code or `i18n-tasks irb`: `to_hash` no longer returns stale content after a value or a nested key changed, and `levels` and `breadth_first` on a single node no longer crash with a `TypeError`. [#829](https://github.com/glebm/i18n-tasks/pull/829) [#858](https://github.com/glebm/i18n-tasks/pull/858)

### Performance

- `mv`, `cp` and `rm` are faster on large data, e.g. `rm 'decidim.admin.*'` on Decidim went from 230 s to 16 s, then to under 10 s, and `mv` peaks at 365 MB instead of 425 MB. They copy a locale whose keys are in several files once. [#845](https://github.com/glebm/i18n-tasks/pull/845) [#852](https://github.com/glebm/i18n-tasks/pull/852) [#858](https://github.com/glebm/i18n-tasks/pull/858)
- Terminal tables print row by row instead of building one string that reached hundreds of megabytes: `unused` and `missing` are faster, use about half the memory, and no longer fail with `Errno::EINVAL` on a large table. The output is unchanged. [#841](https://github.com/glebm/i18n-tasks/pull/841)
  - i18n-tasks now depends on `unicode-display_width` instead of `terminal-table`.
- Locale data is read less often and kept smaller: [#839](https://github.com/glebm/i18n-tasks/pull/839) [#844](https://github.com/glebm/i18n-tasks/pull/844) [#860](https://github.com/glebm/i18n-tasks/pull/860)
  - `add-missing` peaks at 360 MB instead of 430 MB on Mastodon, as tree nodes no longer keep their full key.
  - A file matched by several `data.read` patterns is parsed once instead of once per pattern.
  - `unused` no longer reads the locale files again for each locale that is not configured but has keys in another locale's files, e.g. `en-GB` keys in `en.yml`.

## v1.2.1

- `RailsModelMatcher` and the Prism scanner keep the namespace of a namespaced model in `Foo::Bar.model_name.human` (`activerecord.models.foo/bar`), and `RailsModelMatcher` also in `Foo::Bar.human_attribute_name(:name)` (`activerecord.attributes.foo/bar.name`), instead of using only the class name. [#725](https://github.com/glebm/i18n-tasks/issues/725)
- Fix PluralKeys for languages using OneFewOther rule [#807](https://github.com/glebm/i18n-tasks/pull/807)
- With `search.strict: false`, the plural forms of a key matched by a dynamic expression, e.g. `t("category.#{key}", count: n)`, are no longer reported as unused. [#270](https://github.com/glebm/i18n-tasks/issues/270)

## v1.2.0

- **Behaviour change:** `unused` and `remove-unused` now follow `search.strict` (default `true`) when neither `--strict` nor `--no-strict` is passed, as documented. They used to infer dynamic keys such as `t("category.#{key}")` regardless of the config, so keys only matched by such an expression are now reported as unused. Set `search.strict: false` or pass `--no-strict` to keep the previous output. [#779](https://github.com/glebm/i18n-tasks/pull/779)
- Adds the `prune` command, with `-k` / `--keep-order` to preserve the original key ordering in locale files, consistent with `remove-unused`. [#695](https://github.com/glebm/i18n-tasks/pull/695), [#724](https://github.com/glebm/i18n-tasks/pull/724)
- `ignore_missing` now supports per-locale syntax (just like `ignore_eq_base`), allowing you to ignore different keys for different locales. Backward compatible with the array syntax. [#697](https://github.com/glebm/i18n-tasks/pull/697)
- Prism:
  - Supports ViewComponents and their relative translations. [#694](https://github.com/glebm/i18n-tasks/pull/694)
  - Supports Prism 2.0 (bundled with Ruby head), which attaches comments while parsing and removed `ParseResult#attach_comments!` and `ConstantPathNode#child`. [#770](https://github.com/glebm/i18n-tasks/pull/770)
  - Reads magic comments on more nodes. [#717](https://github.com/glebm/i18n-tasks/pull/717)
  - Handles `model_name` called with safe navigation. [#733](https://github.com/glebm/i18n-tasks/pull/733)
  - Handles telling apart `scope` being falsey or not included in a translation call. [#731](https://github.com/glebm/i18n-tasks/pull/731)
  - Fixes a crash when `human_attribute_name` is called with an interpolated string argument, and `RailsModelMatcher` producing spurious keys for non-static attribute arguments. [#728](https://github.com/glebm/i18n-tasks/pull/728)
  - Fixes `find` crashing on some Ruby files, and on ERB files with multibyte characters before a call, and restores key highlighting: occurrences store the whole source line, like the Parser and ERB scanners, and count positions in characters. Requires Prism >= 0.28. [#788](https://github.com/glebm/i18n-tasks/issues/788), [#789](https://github.com/glebm/i18n-tasks/pull/789), [#794](https://github.com/glebm/i18n-tasks/pull/794)
  - ERB: Code inside ERB comments (`<%# ... %>`) is no longer reported as used keys; only `i18n-tasks-use` magic comments are read. [#746](https://github.com/glebm/i18n-tasks/issues/746), [#763](https://github.com/glebm/i18n-tasks/pull/763)
  - ERB: Reads ERB files as UTF-8 regardless of the locale, fixing `invalid byte sequence in US-ASCII` errors when `LANG` is unset. [#793](https://github.com/glebm/i18n-tasks/pull/793)
- Rails partials allow relative keys, now it is supported by both Parser and Prism scanners and is covered by tests. [#692](https://github.com/glebm/i18n-tasks/pull/692)
- `check-prism` makes better comparison between parsers for candidate keys. [#692](https://github.com/glebm/i18n-tasks/pull/692)
- The OpenAI translator supports `openai_reasoning_effort`, and omits the temperature for reasoning efforts other than `none`.
- Locale files are written atomically. [#780](https://github.com/glebm/i18n-tasks/pull/780)
- The config template documents which value wins when a key is defined in several `data.read` files: the file read last. [#371](https://github.com/glebm/i18n-tasks/issues/371)
- The conservative router keeps blank keys (`''`) and keys containing a dot in their file, instead of moving them to the file of the pattern router. [#579](https://github.com/glebm/i18n-tasks/issues/579), [#796](https://github.com/glebm/i18n-tasks/pull/796)
- Keys split across adjacent string literals, e.g. `t("some.very_long" \ ".key")`, are now found by both the Parser and Prism scanners instead of being reported as unused, including in `scope:` and `human_attribute_name`. With Parser in strict mode, a string literal spanning several lines is now read as a static key or default too, as Prism already did. [#356](https://github.com/glebm/i18n-tasks/issues/356), [#798](https://github.com/glebm/i18n-tasks/pull/798)
- `add-missing` keeps array, number and boolean values as they are in the base locale, instead of writing them as strings such as `'["a", "b"]'`, or replacing `false` and `[]` with the humanized key. [#727](https://github.com/glebm/i18n-tasks/issues/727), [#795](https://github.com/glebm/i18n-tasks/pull/795)
- `search.only` and `search.exclude` patterns such as `*.rb` or `app/**` now match the files found under `search.paths: ["."]`, whose paths start with `./`, so the Ruby and ERB scanners and the built-in exclusions apply there too. [#784](https://github.com/glebm/i18n-tasks/issues/784), [#786](https://github.com/glebm/i18n-tasks/pull/786)
- Unused keys are no longer reported as unused if their parent key is used. [#721](https://github.com/glebm/i18n-tasks/pull/721)
- `::I18n.t` calls are found like `I18n.t` calls, instead of their keys being reported as unused.
- Rails model attribute translations written with slash notation are recognized by `RailsModelMatcher` and the Prism scanner. [#703](https://github.com/glebm/i18n-tasks/pull/703)
- Fixes reading JSON locale files with json 3.x, which accepts `JSON.parse` options only as keyword arguments.
- Translators retain completed request batches when a later batch fails, without writing untranslated source values to the target locale. [#767](https://github.com/glebm/i18n-tasks/pull/767)
- The Google translator works on JRuby again.
- `check-consistent-interpolations` compares plural forms as a group, using the locale's plural rule from rails-i18n: a form used for several counts (e.g. Russian `one`, used for 1, 21, 31, …) must keep `%{count}`, and a form used for one count may spell the number out. Forms the base locale does not have, such as `few`, are now checked too. [#801](https://github.com/glebm/i18n-tasks/pull/801)
- Performance: faster `missing`, `unused`, `normalize` and `check-normalized` (e.g. ~5x for `normalize`), faster key splitting and loading of locale data.
  - [#768](https://github.com/glebm/i18n-tasks/pull/768), [#769](https://github.com/glebm/i18n-tasks/pull/769), [#771](https://github.com/glebm/i18n-tasks/pull/771), [#772](https://github.com/glebm/i18n-tasks/pull/772), [#773](https://github.com/glebm/i18n-tasks/pull/773), [#774](https://github.com/glebm/i18n-tasks/pull/774), [#775](https://github.com/glebm/i18n-tasks/pull/775), [#781](https://github.com/glebm/i18n-tasks/pull/781), [#782](https://github.com/glebm/i18n-tasks/pull/782), [#783](https://github.com/glebm/i18n-tasks/pull/783), [#790](https://github.com/glebm/i18n-tasks/pull/790), [#792](https://github.com/glebm/i18n-tasks/pull/792)

## v1.1.2

- Prism: Missing `require 'prism'` in the scanners fixed.

## v1.1.1

- Prism: Fixes `translate` calls on non-I18n receivers being processed. [#684](https://github.com/glebm/i18n-tasks/pull/684)
- Prism: Adds candidate keys for model_name.human and human_attribute_name. [#684](https://github.com/glebm/i18n-tasks/pull/684)
  - `Event.human_attribute_name(:title)` will now match `activerecord.attributes.event.title` or `attributes.title`.
- Prism: Candidate keys were not added to the `used_tree`. [#684](https://github.com/glebm/i18n-tasks/pull/684)
- Works around a concurrency bug by reverting to serial scanning. [#687](https://github.com/glebm/i18n-tasks/pull/687)

## v1.1.0

- Dropping support for Ruby < 3.1 [#631](https://github.com/glebm/i18n-tasks/pull/631)
- OpenAI translator now uses language names instead of locale codes. [#630](https://github.com/glebm/i18n-tasks/pull/630)
- Renames RubyAstScanner to RubyScanner (deprecated RubyAstScanner name).
- Adds Prism as a dependency.
- Merges PrismScanner into RubyScanner, now configured with:

```yaml
search:
  prism: "rails"
```

to use the Prism scanner with more Rails support and

```yaml
search:
  prism: "ruby"
```

to use the Prism Scanner without Rails support.

- Implements ERB-scanner using Prism, activated with same config as above.
  - The Prism-based scanner handles comments differently vs the `whitequark/parser`-based scanner does.
  - The usage will be for the magic comment line instead of the subsequent line.
  - This should not affect the results of the CLI tasks.
- Loads environment variables via `dotenv` if available. [#395](https://github.com/glebm/i18n-tasks/issues/395)
- Adds CLI command `check-prism` to try the new parser out and see the differences in key detection.
- The Prism-based scanner supports candidate_keys for Rails translations, allowing relative translations in controllers to match either the key scoped to controller and action or only to the controller.
- Translation services now catch errors and save partial results [#642](https://github.com/glebm/i18n-tasks/issues/642)
- Prism: Skips translations from cyclic calls instead of throwing error.
- Adds own client for Google Translate instead of `easy_translate` gem.

## v1.0.15

- Adds a progress bar for translate tasks. [#606](https://github.com/glebm/i18n-tasks/pull/606)
- New watsonx translation backend. [#598](https://github.com/glebm/i18n-tasks/pull/598)
- Improved newline handling for Google Translate backend. [#597](https://github.com/glebm/i18n-tasks/pull/597)
- Spaces are now allowed in key names. [#604](https://github.com/glebm/i18n-tasks/pull/604)
- Better handling of parenthesis-like characters in key names. [#550](https://github.com/glebm/i18n-tasks/pull/550)
- Scanners:
  - Silence parser warning and patch version mismatch for Ruby 3.4.x > 3.4.0 [#612](https://github.com/glebm/i18n-tasks/issues/612)
  - Uses AST-parser for all ERB-files, not just `.html.erb`
  - Fixed regex in `PatternScanner` [#572](https://github.com/glebm/i18n-tasks/issues/572)
  - Adds contextual parser to support more Rails-translations. [#565](https://github.com/glebm/i18n-tasks/pull/565)
  - `RailsModelMatcher` now handles calls without model. [#603](https://github.com/glebm/i18n-tasks/pull/603)
- OpenAI:
  - Model now defaults to gpt-4o-mini. [#622](https://github.com/glebm/i18n-tasks/pull/622)
  - Append JSON instructions to OpenAI system prompt to be able to use response_format json_object [#615](https://github.com/glebm/i18n-tasks/pull/615)
  - Set `log_errors: true` on OpenAI::Client options in order to display HTTP client errors. [#614](https://github.com/glebm/i18n-tasks/pull/614)
- DeepL:
  - Adds support for locale aliases. [#609](https://github.com/glebm/i18n-tasks/pull/609)

## v1.0.14

- Newlines are now preserved when using Google Translate.
  [#567](https://github.com/glebm/i18n-tasks/pull/567)
- Improved locale name handling for Google Translate.
  [#558](https://github.com/glebm/i18n-tasks/pull/558)
- Fixes compatibility with some versions of the i18n gem.
  [#553](https://github.com/glebm/i18n-tasks/pull/553)
- Added `i18n-tasks cp` command.
  [#551](https://github.com/glebm/i18n-tasks/pull/551)
- Parentheses in keys are now supported.
  [#550](https://github.com/glebm/i18n-tasks/pull/550)
- Non-HTML ERB files are now supported.
  [#545](https://github.com/glebm/i18n-tasks/pull/545)
- Adds an optional isolating router that assumes each YAML file is independent.
  [#541](https://github.com/glebm/i18n-tasks/pull/541)
- Adds an optional AST matcher for Rails default_i18n_subject.
  [#538](https://github.com/glebm/i18n-tasks/pull/538) [#539](https://github.com/glebm/i18n-tasks/pull/539)
- Supports DeepL glossaries.
  [#535](https://github.com/glebm/i18n-tasks/pull/535)
- Supports hashes for DeepL and other translators.
  [#531](https://github.com/glebm/i18n-tasks/pull/531)
- Adds configuration for OpenAI prompt.
  [#533](https://github.com/glebm/i18n-tasks/pull/533)
- Adds configuration for OpenAI model.
  [#532](https://github.com/glebm/i18n-tasks/pull/532) [#534](https://github.com/glebm/i18n-tasks/pull/534)

## v1.0.13

- OpenAI translator.
  [#519](https://github.com/glebm/i18n-tasks/pull/519)
- DeepL
  - More robust interpolation handling.
    [#523](https://github.com/glebm/i18n-tasks/pull/523)
  - Configurable formality level.
    [#477](https://github.com/glebm/i18n-tasks/pull/477)
  - Send requests in batches.
    [#474](https://github.com/glebm/i18n-tasks/pull/474)
- Support partially dynamic segments in non-strict mode (e.g. `t "cats.#{cat}-bio.name"`).
  [#509](https://github.com/glebm/i18n-tasks/pull/509)
- Fixes `grep_keys` in Ruby 3+.
  [#492](https://github.com/glebm/i18n-tasks/pull/492)
- Improved handling of older libyaml versions.
  [#493](https://github.com/glebm/i18n-tasks/pull/493)

## v1.0.12

- The heuristic for detecting non-plural keys that look like plural keys has been removed
  because it was causing other issues. Please use `ignore_missing` to handle such keys.
  [#461](https://github.com/glebm/i18n-tasks/issues/461)
- Adds support for plural default values,
  e.g. `t('test', default: { one: '1', other: '2' })`.
  [#464](https://github.com/glebm/i18n-tasks/issues/464)
- Adds the `-p` pattern option to the `missing`, `add-missing`, and `translate-missing` commands.
  [#469](https://github.com/glebm/i18n-tasks/issues/469)
- Relaxes version restriction for the `better_html` depedency to allow v2.x.
  [#471](https://github.com/glebm/i18n-tasks/pull/471)
- Support filenames where locale is separated by a `-`, e.g. `user-en.yml` instead of the usual `user.en.yml`.
  [#467](https://github.com/glebm/i18n-tasks/pull/467)

## v1.0.11

- Fixes `--config` command line flag.
  [#455](https://github.com/glebm/i18n-tasks/pull/455)

- Fixes circular `require` warnings on Ruby 3.1.2.
  [#457](https://github.com/glebm/i18n-tasks/pull/457)

- `*.xlsx` files are now excluded by default.
  [#458](https://github.com/glebm/i18n-tasks/pull/458)

## v1.0.10

- Fixes `relative_exclude_method_name_paths`.
  Previously, the code used `exclude_method_name_paths` instead of `relative_exclude_method_name_paths`.
  [#454](https://github.com/glebm/i18n-tasks/pull/454)

## v1.0.9

- Adds an optional AST matcher for Rails model translations, such as `human_attribute_name`.

  Can be enabled by adding the following to the config:

  ```erb
  <% I18n::Tasks.add_ast_matcher('I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher') %>
  ```

  [#433](https://github.com/glebm/i18n-tasks/pull/433)

## v1.0.8

- Fixes a crash in `strict: false` mode.
  [#445](https://github.com/glebm/i18n-tasks/pull/445)

## v1.0.7

- Fixes an issue with `scope:` argument parsing.
  [#442](https://github.com/glebm/i18n-tasks/pull/442)

## v1.0.6

- Fixes handling of more types of ERB comments.
  [#437](https://github.com/glebm/i18n-tasks/pull/437)

## v1.0.5

- Fixes handling of multiline ERB comments.
  [#431](https://github.com/glebm/i18n-tasks/issues/431)

## v1.0.4

- Fixes handling of ERB comments without a space between `%` and `#` (`<%# ... %>`).
  [#429](https://github.com/glebm/i18n-tasks/pull/429)
- Better support for the `it` gem.
  [#361](https://github.com/glebm/i18n-tasks/issues/361)

## v1.0.3

- Fixes inline block handling in ERB files.
  [#427](https://github.com/glebm/i18n-tasks/pull/427)

## v1.0.2

- Fixes block call handling in ERB files.
  [#425](https://github.com/glebm/i18n-tasks/pull/425)

## v1.0.1

- Fixes `better_html` scanning the project.
  [#422](https://github.com/glebm/i18n-tasks/issues/422)

## v1.0.0

- Log [#StandWithUkraine](https://stand-with-ukraine.pp.ua/) to stderr on every CLI command.
- Improved ERB parsing: Replaces a regexp-based parser with an AST parser.
  [#416](https://github.com/glebm/i18n-tasks/pull/416)
- Fixes compatibility with Psych 4.0+ and Ruby 3.1.
  [#415](https://github.com/glebm/i18n-tasks/pull/415)
- Works around an emoji handling bug in libyaml.
  [#421](https://github.com/glebm/i18n-tasks/pull/421)

## v0.9.37

- Reverted `"#{hash["key"]}"` pattern scanner support because it caused a number of issues.
  [#410](https://github.com/glebm/i18n-tasks/pull/410)
- Drops support for Ruby < 2.6.
  [#2552cdb3](https://github.com/glebm/i18n-tasks/commit/2552cdb36a94a801e64d6b71279353dbbedb1618)

## v0.9.36

- Fixes ActiveSupport 7 compatibility.
  [#403](https://github.com/glebm/i18n-tasks/pull/403)
- Fixes mixed optional and keyword arguments in `I18n::Tasks::BaseTask.new`.
  [#401](https://github.com/glebm/i18n-tasks/issues/401)
- `*.map` files are now ignored by default.
  [#399](https://github.com/glebm/i18n-tasks/pull/399)
- `data` task now supports the `key-values` format that outputs a TSV.
  [#398](https://github.com/glebm/i18n-tasks/pull/398)
- `"#{hash["key"]}"` interpolations are now supported in the pattern scanner.
  [#397](https://github.com/glebm/i18n-tasks/pull/397) [#405](https://github.com/glebm/i18n-tasks/pull/405)
- Forward slash (`/`) is now an allowed character in translation keys.
  [#396](https://github.com/glebm/i18n-tasks/pull/396)

## v0.9.35

- New CLI argument `--config`, to specify the config file location.
  [#394](https://github.com/glebm/i18n-tasks/issues/394)
- Allow relative keys in any Ruby object.
  [#381](https://github.com/glebm/i18n-tasks/issues/381)
- Fix not ignoring missing for pluralization.
  [#389](https://github.com/glebm/i18n-tasks/issues/389)
- A more robust translation interpolation replacement token.
  [#392](https://github.com/glebm/i18n-tasks/pull/392)
- Add `deepl_host` and `deepl_version` to translation config.
  [#384](https://github.com/glebm/i18n-tasks/pull/384)
- Add `*.jpeg` to the default ignore list.
  [#382](https://github.com/glebm/i18n-tasks/pull/382)

## v0.9.34

- Fixes Ruby 3.0 compatibility.
  [#370](https://github.com/glebm/i18n-tasks/issues/370)
- Drops support for Ruby < 2.5.
  [#e71a3bf](https://github.com/glebm/i18n-tasks/commit/e71a3bf37e46606aaaea1df81108f8e43aa4a5a1)

## v0.9.33

- Fixes DeepL translation.
  [#367](https://github.com/glebm/i18n-tasks/pull/367)

## v0.9.32

- Support capitalized region names in locale codes (e.g. "zh-YUE")
  [#357](https://github.com/glebm/i18n-tasks/pull/357)
- DeepL: Fix single value translation.
  [#d31297b5](https://github.com/glebm/i18n-tasks/commit/d31297b557687b022e4534927237e4dfd1fdfd23)
- Fix missing key detection for external keys in non-base locale.
  [#364](https://github.com/glebm/i18n-tasks/issues/364)
- `required_ruby_version`: Allow Ruby 3.x.
- Fix deprecation warnings on Ruby 2.7.1.
  [#352](https://github.com/glebm/i18n-tasks/pull/352)

## v0.9.31

- Add Yandex translator backend.
  [#343](https://github.com/glebm/i18n-tasks/pull/343)
- Fix more Ruby 2.7 warnings.
  [#344](https://github.com/glebm/i18n-tasks/pull/344)

## v0.9.30

- Fix keyword arguments warnings in Ruby 2.7.
  [#342](https://github.com/glebm/i18n-tasks/pull/342)
- Recognize `t!` and `translate!` methods.
  [#329](https://github.com/glebm/i18n-tasks/issues/329)
- Test template now tests for inconsistent interpolations.
  [#317](https://github.com/glebm/i18n-tasks/pull/317)

## v0.9.29

- The `remove_unused` command now supports `--pattern`.
  [#327](https://github.com/glebm/i18n-tasks/pull/327)
- Common audio and video file extensions are now ignored.
  [#324](https://github.com/glebm/i18n-tasks/issues/324)
- The test templates for RSpec and minitest now include consistent interpolations check.
  [#317](https://github.com/glebm/i18n-tasks/pull/317)
- Leaf->tree expansion warnings are no longer issued for plural keys (where they are legal).
  [#314](https://github.com/glebm/i18n-tasks/pull/314)
- Single line comments are now ignored in `.js` and `.es6` files.
  Magic comments are still supported (e.g. `// i18n-tasks-use I18n.t('hello')`).
  [#322](https://github.com/glebm/i18n-tasks/issues/322)
- No longer loads all of `rails-i18n` and doesn't set `I18n.enforce_available_locales`,
  fixing some compatibility issues introduced in v0.9.28.
  [#315](https://github.com/glebm/i18n-tasks/issues/315)

## v0.9.28

- The `missing` command now also detects incomplete pluralizations.
  [#308](https://github.com/glebm/i18n-tasks/issues/308)

## v0.9.27

- Fixes `check-consistent-interpolations` when the same interpolation is used more than once.

## v0.9.26

- `eq-base` command now returns a non-zero exit code if there are any results.
  [#301](https://github.com/glebm/i18n-tasks/pull/301)
- New command, `check-consistent-interpolations`, checks that %-interpolations across all locales are consistent.
  The corresponding ignore setting is `ignore_inconsistent_interpolations`.

  This check also runs as part of the `health` command.

  [#304](https://github.com/glebm/i18n-tasks/pull/304)

## v0.9.25

- Adds an optional `--keep-order` (`-k`) parameter to `remove-unused`.
  When passed, keys in the files are not sorted after removing the unused keys.
  [#297](https://github.com/glebm/i18n-tasks/pull/297)
- Drops support for Ruby < 2.3.
  [#298](https://github.com/glebm/i18n-tasks/pull/298)
- Fixes a rare concurrency issue, most easily reproduced on Rubinius.
  [#300](https://github.com/glebm/i18n-tasks/issues/300)
- Avoid Google / DeepL translating empty keys (a minor optimization).
  [#fc529e78](https://github.com/glebm/i18n-tasks/commit/fc529e78d2421ad08e7a93c0164e5d0be1492e40)

## v0.9.24

- Makes `deepl-rb` and `easy_translate` dependencies optional.
  [#296](https://github.com/glebm/i18n-tasks/issues/296)
- Adds DeepL support to `tree-translate`.
- Removes the deprecated `tree-rename-key` command.
- Removes obsolete XSLX report functionality.

## v0.9.23

Fixes DeepL locale handling.
[#49d6d2b6](https://github.com/glebm/i18n-tasks/commit/49d6d2b6afc548b9753b6356a8b51d136b79ba10)

## v0.9.22

Adds the [DeepL](https://www.deepl.com/pro) Machine Translation service.
[#294](https://github.com/glebm/i18n-tasks/pull/294)

You can use it by passing `--backend=deepl` to `translate-missing`:

```bash
i18n-tasks translate-missing --backend deepl
```

Like Google Translate, DeepL also requires an API key. It can be set either via the `DEEPL_AUTH_KEY` environment
variable, or by setting `translation.deepl_api_key` in `i18n-tasks.yml`.

## v0.9.21

Relaxes the `rainbow` dependency version restriction.

## v0.9.20

`i18n-tasks tree-mv` now defaults to matching key patterns including the locale, consistent with other `tree-` commands.
Fixes [#274](https://github.com/glebm/i18n-tasks/issues/274).

Fixes `missing` ignoring the `-t` argument.
[#271](https://github.com/glebm/i18n-tasks/pull/271)

## v0.9.19

Adds a new configuration setting, `data.external`, for locale data from external dependencies (e.g. gems).
This locale data is never considered unused, and is never modified by i18n-tasks.
[#264](https://github.com/glebm/i18n-tasks/issues/264)

Fixes support for calls such as `t @instance_variable, scope: :static_scope` in the non-AST scanner.
[#1d2c6d0c](https://github.com/glebm/i18n-tasks/commit/1d2c6d0cb7ee20a8db68c52e33ec3c2a382633e6)

Fixes `remove-unused` not removing entire files.
[#260](https://github.com/glebm/i18n-tasks/issues/260)

Fixes `normalize` not removing emptied files.
[#263](https://github.com/glebm/i18n-tasks/issues/263)

## v0.9.18

Fixes support for calls such as `t dynamic_key, scope: :static_scope` in the non-AST scanner.
[#255](https://github.com/glebm/i18n-tasks/pull/255)

## v0.9.17

Adds a new task, `check-normalized`, and the corresponding specs, to verify that all the locale files are normalized.
[#249](https://github.com/glebm/i18n-tasks/issues/249)

Fixes an issue with normalization not happening in certain cases.
[#91b593d7](https://github.com/glebm/i18n-tasks/commit/91b593d7259460e2a3aa7fd731d878e8e35707fc)

There is now a minitest template file available.
[#250](https://github.com/glebm/i18n-tasks/pull/250)

Internally, Erubi is now used instead of Erubis for parsing the config file.
[#247](https://github.com/glebm/i18n-tasks/issues/247)

## v0.9.16

Improves handling of interpolations in `translate-missing` when multiple interpolations are present.

## v0.9.15

Adds new configuration options to the built-in scanners to enable support for non-standard messages and receivers.

For example, to support the [`it` gem](https://github.com/iGEL/it):

```ruby
# lib/i18n_tasks_it.rb
# The "it" gem support for i18n-tasks
I18n::Tasks.add_scanner(
  '::I18n::Tasks::Scanners::RubyAstScanner',
  receiver_messages: [nil, AST::Node.new(:const, [nil, :It])].product(%i[it]),
  only: %w[*.rb]
)
I18n::Tasks.add_scanner(
  '::I18n::Tasks::Scanners::PatternWithScopeScanner',
  translate_call: /(?<=^|[^\w'\-.]|[^\w'\-]It\.|It\.)it/,
  exclude: %w[*.rb]
)
```

```yaml
# config/i18n-tasks.yml.erb
<% require './lib/i18n_tasks_it' %>
```

## v0.9.14

- AST scanner: support nested `t` calls in ruby files.
  [#c61f4e00](https://github.com/glebm/i18n-tasks/commit/c61f4e00ee67d7e9963ddb44ed3228f551cc1cad)

- Exclude `*.swf` and `*.flv` files by default.
  [#233](https://github.com/glebm/i18n-tasks/issues/233)

## v0.9.13

This release removes a GPL-licensed dependency, `Term::ANSIColor`, with the MIT-licensed Rainbow gem.

Thanks, @ypresto, for [discovering](https://github.com/glebm/i18n-tasks/issues/234)
and [fixing](https://github.com/glebm/i18n-tasks/pull/235) the issue!

## v0.9.12

This is a minor bugfix release.

- Do not warn about "adding children to leaf" for keys found in source.
  [#228](https://github.com/glebm/i18n-tasks/pull/228)
- Fix an issue with nested keys with the `scope` argument in views.
  [#224](https://github.com/glebm/i18n-tasks/issues/224)

## v0.9.11

This is a minor bugfix release.

- Fixes another issue with the `scope` argument in views.
  [#224](https://github.com/glebm/i18n-tasks/issues/224)

## v0.9.10

This is a minor bugfix release.

- Fixes parenthesized `t()` calls with a `scope` argument in views.
  [#224](https://github.com/glebm/i18n-tasks/issues/224)
- Fixes the `i18n-tasks irb` task.
  [#222](https://github.com/glebm/i18n-tasks/issues/222)

## v0.9.9

This release fixes an issue with dynamic scope arguments in views.

This affects calls like the following:

```erb
<%= t('key', scope: dynamic) %>
```

Previously, i18n-tasks would incorrectly parse it as `key`. Now, such calls are ignored.

[#213](https://github.com/glebm/i18n-tasks/issues/213)

## 0.9.8

This release adds the `mv` command for renaming/moving the keys.
[#116](https://github.com/glebm/i18n-tasks/issues/116)

## 0.9.7

This is a minor bugfix release.

- Fixed `add-missing` command ignoring the locales argument.
  [#205](https://github.com/glebm/i18n-tasks/issues/205)
- Always require `PatternMapper` so that it doesn't need requiring in the config.
  [#204](https://github.com/glebm/i18n-tasks/issues/204)
- If `internal_locale` is set to a locale that's not available, reset it to `en` and print a warning.
  [#202](https://github.com/glebm/i18n-tasks/issues/202)

## 0.9.6

This is a minor bugfix release.

- Fixes the `ignore_lines` PatternScanner feature. [#206](https://github.com/glebm/i18n-tasks/issues/206)
- Allows `:` to be a part of the key. [#207](https://github.com/glebm/i18n-tasks/issues/207)
- Fixes translation of plural HTML keys. [#193](https://github.com/glebm/i18n-tasks/issues/193)

## 0.9.5

- Add a `PatternMapper` scanner for mapping bits of code to keys [#191](https://github.com/glebm/i18n-tasks/issues/191).
- Add missing keys with `nil` value by passing `--nil-value` to `add-missing`. [#170](https://github.com/glebm/i18n-tasks/issues/170)
- Requiring `i18n-tasks` no longer overrides `I18n.locale`. [#190](https://github.com/glebm/i18n-tasks/issues/190).

## 0.9.4

- Improve reporting for reference keys throughout.

## 0.9.3

- Support i18n `:symbol` reference keys. [#150](https://github.com/glebm/i18n-tasks/issues/150)
- Fixes dynamic key matching issue with nested `#{}`. [#180](https://github.com/glebm/i18n-tasks/issues/180)

## 0.9.2

- Fix ActiveSupport >= 4.0 but < 4.2 compatibility. [#178](https://github.com/glebm/i18n-tasks/issues/178)
- Locale file path rewriting now matches locales as directories and multiple instances of the locale in the path. [#176](https://github.com/glebm/i18n-tasks/issues/176) [#177](https://github.com/glebm/i18n-tasks/issues/177)

## 0.9.1

- New method: `I18n::Tasks.add_scanner(scanner_class_name, scanner_opts)` to add a scanner to the default configuration.
- New method: `I18n::Tasks.add_commands(commands_module)` to add commands to `i18n-tasks`.
- Only match `I18n` or `nil` receivers in PatternScanner.

## 0.9.0

- Support for multiple scanners.
- AST scanner for `.rb` files.
- `default:` argument support for `add-missing -v`. AST scanner only. [#55](https://github.com/glebm/i18n-tasks/issues/55)
- Recognize that only `t` calls can use relative keys, not `I18n.t`. AST scanner only. [#106](https://github.com/glebm/i18n-tasks/issues/106)
- Strict mode enabled by default, can be configured via `search.strict`. New argument: `--no-strict`.
- `search.include` renamed to `search.only`.

## 0.8.7

- New interpolation value for `add-missing -v`: `%{key}`. [Stijn Mathysen](https://github.com/stijnster) [#164](https://github.com/glebm/i18n-tasks/pull/164)
- When adding keys from non-default locales, merge base locale first, then the others. [#162](https://github.com/glebm/i18n-tasks/issues/162)

## 0.8.6

- Report missing keys found in source in all the locales. [#162](https://github.com/glebm/i18n-tasks/issues/162)
- Fix `data-remove` task. [#140](https://github.com/glebm/i18n-tasks/issues/140)
- Non-zero exit code on `health`, `missing`, and `unused` if such keys are present. [#151](https://github.com/glebm/i18n-tasks/issues/151)
- XLSX report compatibility with the OSX Numbers App. [#159](https://github.com/glebm/i18n-tasks/issues/159)
- RSpec template compatibility with `config.expose_dsl_globally = false`. [#148](https://github.com/glebm/i18n-tasks/issues/148)
- `bundle show vagrant` example in the config template is no longer interpolated .[#161](https://github.com/glebm/i18n-tasks/issues/161)

## 0.8.5

- Fix regression: Plugin support [#153](https://github.com/glebm/i18n-tasks/issues/153).

## 0.8.4

- Support relative keys in mailers [#155](https://github.com/glebm/i18n-tasks/issues/155).

## 0.8.3

- Fix regression: ActiveSupport < 4 support [#143](https://github.com/glebm/i18n-tasks/issues/143).

## 0.8.2

- Fix failure on nil values in the data config [#142](https://github.com/glebm/i18n-tasks/issues/142).

## 0.8.1

- The default config file now excludes `app/assets/images` and `app/assets/fonts`. Add `*.otf` to ignored extensions.
- If an error message occurs when scanning, the error message now includes the filename [#141](https://github.com/glebm/i18n-tasks/issues/141).

## 0.8.0

- Parse command line arguments with `optparse`. Remove dependency on Slop.
  Simplified commands DSL: options are mostly passed directly to optparse.
- `search.relative_roots` default changed from from `%w(app/views)` to
  `%w(app/views app/controllers app/helpers app/presenters)`.
- `add-missing` now adds keys detected in source to all locales (previously just base) [#134](https://github.com/glebm/i18n-tasks/issues/134).
- The default spec template no long requires `spec_helper` by default [Daniel Levenson](https://github.com/dleve123) [#135](https://github.com/glebm/i18n-tasks/pull/135).
- `search.exclude` now appends to and not overrides the default exclude list. More extensions excluded by default:
  _.css, _.sass, _.scss, _.less, _.yml, and _.json. [#137](https://github.com/glebm/i18n-tasks/issues/137).

## 0.7.13

- Fix relative keys when controller name consists of more than one word by [Yuji Nakayama](https://github.com/yujinakayama) [#132](https://github.com/glebm/i18n-tasks/pull/132).
- Support keys with UTF8 word characters in the name. [#133](https://github.com/glebm/i18n-tasks/issues/133).
- Change missing report column title from "Details" to "Value in other locales or source", display the locale [#130](https://github.com/glebm/i18n-tasks/issues/130).

## 0.7.12

- Handle relative keys in controllers nested in modules by [Alexander Tipugin](https://github.com/atipugin). [#128](https://github.com/glebm/i18n-tasks/issues/128).
- Only write files that changed [#125](https://github.com/glebm/i18n-tasks/issues/125).
- Allow `[]` in the non-strict scanner pattern [#127](https://github.com/glebm/i18n-tasks/issues/127).

## 0.7.11

- Set slop dependency to 3.5 to ensure Ruby 1.9 compatibility ([#121](https://github.com/glebm/i18n-tasks/pull/121)).
  MRI 1.9 EOL is [February 23, 2015](https://www.ruby-lang.org/en/news/2014/01/10/ruby-1-9-3-will-end-on-2015/).
  We will support 1.9 until rbx and jruby support 2.0.

## 0.7.10

- Support relative keys in controller action with argument

## 0.7.9

- Support relative keys in Rails controller actions by [Jessie A. Young](https://github.com/jessieay). [#46](https://github.com/glebm/i18n-tasks/issues/46).
- Minor fixes

## 0.7.8

- Fix Google Translate issues with non-string keys [#100](https://github.com/glebm/i18n-tasks/pull/100)
- Fix an issue with certain HAML not being parsed [#96](https://github.com/glebm/i18n-tasks/issues/96) [#102](https://github.com/glebm/i18n-tasks/pull/102)
- Fix other minor issues

## 0.7.7

- Fix regression: keys are sorted once again [#92](https://github.com/glebm/i18n-tasks/issues/92).

## 0.7.6

- Add a post-install notice with setup commands
- Fix a small typo in the config template [#91](https://github.com/glebm/i18n-tasks/pull/91).
- Fix `find` crashing on relative keys (regression)

## 0.7.5

Dynamic key usage inference fixes by [Mikko Koski](https://github.com/rap1ds):

- Append `:` to keys ending with dot '.' (to scan `t('category.' + cat)` as `t('category.:')`)
- Consider keys ending with `:` as match expressions
- Make `@` a valid character for keys (to allow `t("category.#{@cat}"`)

## 0.7.4

- Fix `add-missing --help`
- Fix a minor issue with `health` [#88](https://github.com/glebm/i18n-tasks/issues/88)

## 0.7.3

- New task `translate-tree`
- Bugs fixed: [nil values and Google Translate](https://github.com/glebm/i18n-tasks/issues/85), [config file encoding issue](#82).

## 0.7.2

- i18n-tasks now analyses itself! `internal_locale` setting has been added, that controls i18n-tasks reporting language.
  English and Russian are available in this release.

## 0.7.1

- 1.9.3 compatibility

## 0.7.0

New tasks:

- `i18n-tasks health` to display missing and unused keys along with other information
- `i18n-tasks tree-` to manipulate trees
- `i18n-tasks data-` to look up and manipulate locale data
- Better `help` for all commands
- Minor bug fixes

Internally:

- Refactored commands DSL
- `add-missing`, `remove-unused` implemented in terms of the new `tree-` commands

## 0.6.3

- Strict mode added for `unused` and `remove-unused`. When passed `-s` or `--strict`, these tasks will not attempt to infer dynamic key usages, such as `t("category.#{category.key}")`.
- Arrays are now supported as values for Google Translate [#77](https://github.com/glebm/i18n-tasks/issues/77)

## 0.6.2

- New task to show locale data: `i18n-tasks data`
- New output format: `keys`, e.g. `i18n-tasks data -fkeys`
- Fix an issue with a top-level dynamic key breaking unused detection [#75](https://github.com/glebm/i18n-tasks/issues/75)
- Document [magic comment hints](https://github.com/glebm/i18n-tasks#fine-tuning)

## 0.6.1

- Fix Google Translate issue with plural keys and missing billing info error

## 0.6.0

- New output format options for reports: yaml, json, and inspect.
- Templates for config and rspec.
- Keys with values same as base locale have been moved from `missing` into a separate task, `eq-base`.
- `missing` now also shows keys that are present in some locale but not in base locale.
- Terminal output: no more Type column in `missing`, first code usage shown for keys missing base value.
- `relative_roots` configuration key moved to `search.relative_roots`, deprecation warning (removed in the next minor).

## 0.5.4

- ActiveSupport 3 compatibility

## 0.5.3

- Fix Google translate regression
- More robust config output

## 0.5.2

- Ignore lines during search with `config.search.ignore_lines`. Ignores comments by default.
- Fixed minor issues with `i18-tasks config` output.

## 0.5.1

- Fix [conservative router](https://github.com/glebm/i18n-tasks#conservative-router).
- Conservative router is now the default.

## 0.5.0

- internals refactored to use trees everywhere
- type `guide` in `i18n-tasks irb` to learn more about the commands
- (remove-)unused tasks now work per locale
- `ignore` settings are shown on `i18n-tasks config`
- Rubinius 2.2.7 compatibility

## 0.4.5

- Respect tty color setting

## 0.4.4

- Fix google translate issues with plural keys and translating from non-base locale

## 0.4.3

- Ruby 1.9 compatibility

## 0.4.2

- Ruby 1.9.3-compatible again

## 0.4.1

- Improved error messages across the board
- Fixed google translate issue with \_html keys [#67](https://github.com/glebm/i18n-tasks/issues/67).

## 0.4.0

- In addition to pattern router, a new conservative router that keeps the keys in place. (See [#57](https://github.com/glebm/i18n-tasks/issues/57))
- `i18n-tasks irb` for debugging
- This release is a major refactoring to use real trees internally (as opposed to nested hashes).
  Real trees allow for much easier [traversal](/lib/i18n/tasks/data/tree/traversal.rb).
  With these trees, information can be associated with each node, which allows for things like the conservative router.
- Accept keys with dashes (`-`) [#64](https://github.com/glebm/i18n-tasks/issues/64).

## 0.3.11

- Improve plural key handling

## 0.3.10

- New (de)serialization options in config
- `add-missing` placeholder argument can now use %{base_value}.

## 0.3.9

- Fix regression: Remove ActiveSupport::HashWithIndifferentAccess from locale data output

## 0.3.8

- Fix activesupport ~3.x compatibility issue (#45).

## 0.3.7

- Catch Errno::EPIPE to allow `i18n-tasks <command> | head` for large reports
- Improved i18n-tasks config output

## v0.3.6

- fix issue with Google Translate

## v0.3.5

- `config.locales` is now picked up by default from paths do data files. `base_locale` defaults to `en`.

## v0.3.3..v0.3.4

- Bugfixes

## v0.3.2

- Tasks that accept locales now accept them as the first argument(s)

## v0.3.0

- i18n-tasks is a binary now (instead of rake tasks). All tasks / commands now accept various options, and there is no need for as many of them as before.
- Works faster on Rails as it doesn't load anything but the gem, but now requires `base_locale` and `locales` to be set in config.

## v0.2.21..v0.2.22

- `rake i18n:usages[pattern]`
- performance regression fixes

## v0.2.20

- `rake i18n:usages` report

## v0.2.17..v0.2.19

- Bugfixes

## v0.2.16

- Key search extracted into its own class, and a custom scanner can now be provided.
- Removed support for deprecated settings

## v0.2.15

- More robust I18n.t call detection (detect I18n.translate and multiline calls)

## v0.2.14

- Google Translate fixes: preserve interpolations, set correct format based on the key (text or html).

## v0.2.13

- New setting relative_roots for relative key resolution (default: %w(app/views))
- fix google translation attempts to translate non-string keys

## v0.2.11 .. v0.2.12

- New task: `i18n:remove_unused`

## v0.2.5..0.2.10

- config/i18n-tasks.yml now processed with ERB
- can now be used with any ruby apps, not just Rails
- more locale formats are considered valid
- `i18n:missing` accepts locales
- `i18n:missing` supports plural keys

## v0.2.4

- more powerful key pattern matching with sets and backtracking

## v0.2.3

- spreadsheet report, tests run on rbx

## v0.2.2

- improved output with terminal-table

## v0.2.1

- fill tasks renamed, fix symbol key search

## v0.2.0

- 3 more prefill tasks, including Google Translate
- tasks renamed

## v0.1.8

- improved search: no longer uses grep, more robust detection (@natano)

## v0.1.7

- ability to route prefill output via data.write config
- multiple configuration variables renamed (still understands old syntax with deprecation warnings)

## v0.1.6

- New key pattern syntax for i18n-tasks.yml a la globbing

## v0.1.5

- Removed get_locale_data, added data configuration options

## v0.1.4

- Fix relative keys in partials (@paulfioravanti)
- Fix i18n:missing when nothing is missing (@tamtamchik)

## v0.1.3

- detect countable keys as used for unused task
- account for non-string keys coming from yaml (thanks @lichtamberg)

## v0.1.2

- added grep config options (thanks @dmke)
- improved terminal output
