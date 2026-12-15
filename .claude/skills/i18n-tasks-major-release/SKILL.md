---
name: i18n-tasks-major-release
description: Prepare a major release of i18n-tasks by working through DEPRECATIONS.md. Removes what is deprecated, turns the "To deprecate" entries into warnings, and updates the templates, README and CHANGES.md "Upgrading" notes. Use when a maintainer asks to prepare, plan or start the next major version (e.g. 2.0.0), or to remove deprecated code.
---

# Preparing a major release of i18n-tasks

A minor release never removes or changes public behaviour: it deprecates (see "Deprecations" in `AGENTS.md`).
The major release is when that list is paid off. `DEPRECATIONS.md` is the list:

- **The table**: everything that prints a `[DEPRECATED]` warning. Remove it in this major.
- **"To deprecate"**: methods that are kept without a warning, because apps' copied specs call them. Deprecate them
  in this major, so they move into the table and are removed in the major after it.

Work on a branch and open a draft PR. Do not bump `lib/i18n/tasks/version.rb` or release anything unless the
maintainer asks.

## 1. Take stock

1. Read `DEPRECATIONS.md`, the `## Unreleased` section of `CHANGES.md`, and "Deprecations" in `AGENTS.md`.
2. List every warning in the code, and check each has a row (`spec/deprecations_doc_spec.rb` checks this too):

   ```sh
   grep -rnE "warn_deprecated(_method)?\b" lib | grep -v "def warn_deprecated"
   ```

3. Write the plan in the PR description before changing code: one line per row and per "To deprecate" entry, with
   what is removed or deprecated and what users change.

## 2. Write the "Upgrading" notes first

Write them while the rows still say what replaces what. Under `## Unreleased`, `### Upgrading` in `CHANGES.md`
(sections and wording as in `CONTRIBUTING.md`):

- One entry per removed config key, class or method, grouped as the table groups them: what was removed, who is
  affected, and the exact replacement from the row's "Use instead" column.
- One entry telling apps that copied `spec/i18n_spec.rb` or `test/i18n_test.rb` from `templates/` to copy them
  again, if the "To deprecate" methods start warning.
- Config keys first, then scanner and translator classes, then `BaseTask` methods: config affects the most users.

## 3. Remove what the table lists

For each row, in the file named in its "Warned in" column:

- Delete the deprecated method, config key handling, class or alias, and its `warn_deprecated` call. For a config
  key, make sure the old key is now ignored or rejected the way unknown keys are, and say which in the Upgrading
  entry.
- Delete its examples in `spec/deprecated_methods_spec.rb` (or the spec that tests that warning), and any helper or
  fixture only they use.
- Search for the name everywhere, including `README.md`, `doc/`, `templates/`, `config/i18n-tasks.yml`,
  `templates/config/i18n-tasks.yml`, comments and `@deprecated` YARD tags, and remove or update each mention:

  ```sh
  grep -rn "missing_diff_forest" --include="*.rb" --include="*.md" --include="*.yml" .
  ```

- Delete the row. When the table is empty, keep its heading and an empty table, so the doc spec still runs.

Extension points (data adapters, translator backends, scanners, custom tasks) only change shape here, and each
change needs its own Upgrading entry with a before/after example.

## 4. Deprecate the "To deprecate" entries

For each entry, as `AGENTS.md` describes for any deprecation:

1. Add `warn_deprecated_method "name", "replacement"` at the top of the method. Keep the method working.
2. Add an example to `spec/deprecated_methods_spec.rb`: it warns once and returns what the replacement returns.
3. Move the entry to the table, with "Since" set to this major's version (or "Unreleased") and "Remove in" set to
   "next major".
4. Change every spec, template and doc that still calls it to call the replacement. `spec/templates_spec.rb` checks
   that the templates call no old method.
5. Update the method's comment: replace "Kept, not deprecated" with an `@deprecated` tag naming the replacement.

Remove the "To deprecate" section once it is empty, or leave it with a line saying there is nothing to deprecate.

## 5. Check

1. `bundle exec rspec`: no failures, and no `[DEPRECATED]` line in the output except from the deprecation specs.
2. `bundle exec rubocop`.
3. `grep -rnE "warn_deprecated(_method)?\b" lib` matches only the "To deprecate" entries you just added.
4. Run the real-app comparison from `AGENTS.md` on main and the branch. Output must stay the same except where an
   Upgrading entry says why it changed, e.g. an app that still used a removed config key.
5. Copy `templates/rspec/i18n_spec.rb` into a test app and run it: it must pass and print no warning.

## 6. Open the PR

A draft PR titled like "Prepare vX.0.0: remove deprecations". The description lists each removal and deprecation
with its Upgrading entry and links the rows' original PRs. Keep it as one PR unless the maintainer asks to split it:
the Upgrading notes are read as one list.
