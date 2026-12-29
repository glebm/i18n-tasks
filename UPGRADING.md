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
   | `t(".key")` in a controller concern | Rails looks the key up under the controller and action that run it, which i18n-tasks cannot see. Add those keys to `ignore_unused`, or use full keys |
   | `t(".key")` in a helper | Rails looks the key up under the view that calls the helper. Use a full key, or add the view's key to `ignore_unused` |
   | `t(".key")` in a private controller method | Rails uses the action that calls it. If that key is now missing, the app was missing it before too: add it |
   | Nowhere | It is unused, and can be removed |

   Write keys in `ignore_unused` without the locale: `posts.index.title`, not `en.posts.index.title`. Then repeat step 4,
   until the only `>` lines left for `unused` are keys that can be removed.

   **If your locale files have reference keys** (`alias: :section`), do this before you run `add-missing`, which can
   replace existing translations when Prism is on. A fix is planned for 2.0.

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
   [DEPRECATIONS.md](https://github.com/glebm/i18n-tasks/blob/main/DEPRECATIONS.md).

## From 1.4 to 2.0

_Planned, not final._ Upgrade to the latest 1.x first and follow the steps above, because 2.0 has no `check-prism`. A
project without `[DEPRECATED]` warnings needs no other change.

2.0 scans Ruby and ERB files with Prism only, and `mode` is `"rails"` when it is not set. Without Rails, set
`mode: "ruby"`. It stops with an error if `search.prism`, `ast_matchers` or `receiver_messages` is still set.
