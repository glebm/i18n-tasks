# Upgrading i18n-tasks

Steps for people and coding agents. [CHANGES.md](https://github.com/glebm/i18n-tasks/blob/main/CHANGES.md) lists every change.

## From 1.3 to 1.4

Most projects can upgrade to 1.4 without changes. Read
["Upgrading" in the 1.4.0 release notes](https://github.com/glebm/i18n-tasks/blob/main/CHANGES.md#v140) first if you
translate with OpenAI, watsonx or DeepL, list keys per locale in `ignore_missing`, or have a Prism extension in `lib/`.

1.4 also warns about what 2.0 removes. Do these steps before you upgrade to 2.0.

> **Do not run `remove-unused` until step 5 is done.** After you change the scanner, `unused` can list keys that your app
> uses, and `remove-unused` would delete them.

1. **Save what i18n-tasks reports now**, after upgrading to 1.4 and before changing the config:

   ```sh
   mkdir -p tmp
   bundle exec i18n-tasks check-prism # leave this out if you already have `prism: "rails"` or `"ruby"`
   bundle exec i18n-tasks unused -f keys > tmp/unused-before.txt
   bundle exec i18n-tasks missing -f keys > tmp/missing-before.txt
   ```

   `unused` and `missing` exit with 1 when they list keys. That is not an error. `check-prism` writes
   `tmp/i18n_tasks_check_prism.md`, for step 5. It needs the old settings, so do not run it after step 3.

2. **Set `search.mode`** in `config/i18n-tasks.yml`. It needs 1.4: older versions ignore it without a warning.

   ```yaml
   search:
     mode: "rails" # or "ruby" for a project without Rails
   ```

   If you have `prism: "rails"` or `"ruby"`, rename it to `mode:` and keep its value. Replace `prism: false` with one of
   the two modes, and `prism: true` with `mode: "rails"`, which it meant.

3. **Remove or port what 2.0 drops:**

   - `ast_matchers` with `RailsModelMatcher` or `DefaultI18nSubjectMatcher`: remove them. `mode: "rails"` does both.
   - Your own `ast_matchers`, or `receiver_messages`: port them to a
     [Prism extension](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/references/prism-extensions.md)
     with `match`.
   - Prism extensions written for 1.3, whose superclass is in `PrismExtensions`:
     [port them](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/references/prism-extensions.md#porting-from-prismextensions).
     Often only the superclass changes. The keys they find stay the same.
   - `relative_roots`: keep it if you have Slim, Haml or other templates. Ruby and ERB files no longer use it.
   - `# i18n-tasks-skip-prism` comments: remove them. 2.0 ignores them.

4. **Compare:**

   ```sh
   bundle exec i18n-tasks unused -f keys | diff tmp/unused-before.txt -
   bundle exec i18n-tasks missing -f keys | diff tmp/missing-before.txt -
   ```

5. **Explain every line that starts with `>`.** These keys are newly reported. The `check-prism` report from step 1 shows
   the file and line of each key that only one scanner finds.

   | Where the key is used | What to do |
   | --- | --- |
   | `t(".key")` in a cell, a presenter, a component outside `app/components`, or another folder of `relative_roots` | Add an extension with [`scopes`](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/references/prism-extensions.md#scopes). The key is in use |
   | Your own translation helper | Add an extension with `match`. The key is in use |
   | `t(".key")` in a controller concern | Rails looks the key up under the controller and action that run it, which i18n-tasks cannot see. Name those keys in comments, such as `# i18n-tasks-use t("posts.index.title")`, or use full keys. With only `ignore_unused`, `health` fails in 2.0 |
   | `t(".key")` in a helper | Rails looks the key up under the view that calls the helper. Use a full key, or name the view's key in an `i18n-tasks-use` comment. With only `ignore_unused`, `health` fails in 2.0 |
   | `t(".key")` in a private controller method | Rails uses the action that calls it. If that key is now missing, the app was missing it before too: add it |
   | Nowhere | It is unused, and can be removed |

   Write the keys in comments without the locale: `posts.index.title`, not `en.posts.index.title`. Then repeat step 4,
   until the only `>` lines left for `unused` are keys that can be removed.

   **If your locale files have reference keys** (`alias: :section`), do this before you run `add-missing` with 1.4,
   which can replace existing translations when Prism is on. 2.0 fixes this.

   - If your code reads keys below a reference, such as `t("alias.title")`, add `alias.*` to `ignore_missing`. Otherwise
     `missing` lists `alias` and `section.title` although they exist, and `add-missing` replaces both.
   - If another locale has a reference that the base locale lacks, add it to the base locale. Otherwise `add-missing`
     replaces the base locale's text of the reference's target.

6. **Update a copied spec.** If `spec/i18n_spec.rb` or `test/i18n_test.rb` calls `i18n.missing_keys`, copy it again:

   ```sh
   cp $(bundle exec i18n-tasks gem-path)/templates/rspec/i18n_spec.rb spec/
   # or
   cp $(bundle exec i18n-tasks gem-path)/templates/minitest/i18n_test.rb test/
   ```

   If you changed the file, rename the calls instead: `missing_keys` to `missing_locale_forest`, `unused_keys` to
   `unused_locale_forest`, `inconsistent_interpolations` to `inconsistent_interpolations_locale_forest`, and
   `leaves.count` to `key_count`.

7. **Check your translation backend**, if you use `translate-missing` or `tree-translate`. Only they print these warnings:

   - `deepl-rb` 3.x: upgrade the gem to 4.x, and remove `deepl_version` and `DEEPL_VERSION`.
   - DeepL with a target locale `en` or `pt`: map it to a variant, such as `en-US` or `pt-BR`, in `deepl_locale_aliases`.
   - `translation.api_key` for Google Translate: rename it to `google_translate_api_key`.
   - `backend: yandex`: switch to another backend.

8. **Run your specs and `bundle exec i18n-tasks health`.** You are done when neither prints `[DEPRECATED]`. If you have
   custom tasks or other code that calls i18n-tasks, run it too, and look its warnings up in
   [DEPRECATIONS.md](https://github.com/glebm/i18n-tasks/blob/v1.4.0/DEPRECATIONS.md).

## From 1.4 to 2.0

**Upgrade to 1.4 first, and follow the steps above.** 2.0 removes what 1.4 warns about, and has no `check-prism` to compare
the scanners with. If nothing prints `[DEPRECATED]` with 1.4, only these things can change:

- **You translate with OpenAI, and set `openai_model` to anything but `gpt-6-luna` without an `openai_reasoning_effort`:**
  2.0 no longer sends `temperature: 0` for you. Set `openai_temperature: 0` to keep it. Leave it out for models that always
  reason, which reject it.
- **Your models have error messages given as symbols**, such as `errors.add(:base, :too_many)`, and you use
  `mode: "rails"`: `missing` now lists those without a text, which can fail your i18n spec. Add the texts, or add the keys
  to `ignore_missing`. If a model's name has a custom acronym (`inflect.acronym "OAuth"`), such as `OAuthApp`,
  i18n-tasks looks for its keys under another name: add them to `ignore_missing` as `missing` lists them (`o_auth_app`), and
  to `ignore_unused` as your locale files have them (`oauth_app`).
- **`missing` may list more keys:** a key that a reference (`alias: :section`) leads to and that does not exist, or a key
  without a translation that another call only finds under a fallback key. If you added `alias.*` to `ignore_missing` in
  step 5, you can remove it: 2.0 follows references in each locale.
- **`unused` may list more keys**, if your locale files have references: those that no call reads in that locale. With
  `link: :a` in `en` and `link: :b` in `de`, 2.0 lists `en.b` and `de.a`.
  Add what `missing` lists before you run `remove-unused`. If a locale lacks a reference or a text, `unused` can list a
  text that `add-missing` would still use.
- **You have relative keys that Prism cannot resolve**, such as `t(".title")` in a cell, a helper or a controller concern:
  `health` now lists them and fails, and other commands warn. Step 5 above says what to do for each. `ignore_unused` does
  not count, as it does not say which key the code uses.
- **You have code that uses i18n-tasks from Ruby**, such as a custom scanner or task: see the last table below.

2.0 stops with an error that names the setting, the method or the locale if you missed one of these:

| Removed | Use instead |
| --- | --- |
| `search.prism` | `search.mode`, with the same value: `"rails"` or `"ruby"`. For `prism: false`, steps 1 to 5 above, then set `mode` to one of them |
| `search.ast_matchers`, `search.receiver_messages` | Nothing for the built-in matchers with `mode: "rails"`, otherwise a [Prism extension](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/references/prism-extensions.md) |
| `I18n::Tasks.add_ast_matcher`, in the config or in Ruby code | As for `search.ast_matchers` |
| `search.relative_roots` with folders of your own, such as `app/cells`, or `search.relative_exclude_method_name_paths`, and no `search.mode` | Steps 1 to 5 above, then set `mode` |
| `RubyAstScanner` or `PrismScanner` in `search.scanners` | `::I18n::Tasks::Scanners::RubyScanner` |
| `remove-unused` without `search.mode` | Steps 1 to 5 above, then set `mode`. `unused` still runs without it |
| `search.scanner` | `search.scanners`, a list of `[ScannerClass, options]` |
| `search.include` | `search.only` |
| `search.ignore_lines` | The `ignore_lines` option of the pattern scanner, in `search.scanners` |
| `search.exclude_method_name_paths` | `search.relative_exclude_method_name_paths` |
| `relative_roots` at the top level | `search.relative_roots` |
| `missing_keys`, `unused_keys` and `inconsistent_interpolations`, in a copied spec | Step 6 above |
| `translation.backend: yandex` | Another backend |
| `deepl-rb` 3.x | `deepl-rb` 4.x |
| DeepL with a target locale `en` or `pt` | A variant such as `en-US` or `pt-BR`, in `deepl_locale_aliases` |

It ignores these, so look for them yourself:

| Removed | Use instead |
| --- | --- |
| No `search.mode` in a project without Rails | Set `mode: "ruby"`. The default is now `"rails"` |
| `search.relative_roots` and `search.relative_exclude_method_name_paths` for Ruby and ERB files, when `mode` is set | Nothing with `mode: "rails"`, or an extension with `scopes`. Slim, Haml and other files still use it |
| `# i18n-tasks-skip-prism` comments | Remove them. The file is scanned |
| `translation.api_key` for Google Translate | `google_translate_api_key` |
| `deepl_version`, `DEEPL_VERSION` | Remove them |

In Ruby code, these are gone:

| Removed | Use instead |
| --- | --- |
| `PrismScanner`, `RubyAstScanner` | `RubyScanner`, with `mode: "rails"` or `"ruby"` |
| `PrismExtensions` | [`Extensions`](https://github.com/glebm/i18n-tasks/blob/main/skills/i18n-tasks-prism-extension/references/prism-extensions.md#porting-from-prismextensions) |
| `AstMatchers` | An extension, in `search.extensions` or added with `I18n::Tasks.add_extension` |
| `RubyAstCallFinder`, `LocalRubyParser`, `RubyParserFactory`, `Occurrence.from_range` | Nothing. If your own code uses the `parser` or `ast` gem, add it to your `Gemfile` |
| Other `BaseTask` methods that 1.4 warns about, such as `missing_diff_forest` or `data_forest` | The replacement in the [list of 1.4](https://github.com/glebm/i18n-tasks/blob/v1.4.0/DEPRECATIONS.md) |
