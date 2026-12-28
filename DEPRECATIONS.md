# Deprecations

Everything that prints a `[DEPRECATED]` warning, and what to use instead. Remove these in the next major release. "To deprecate" below lists what does not warn yet.

| Deprecated | Use instead | Warned in | Since | Remove in |
| --- | --- | --- | --- | --- |

Nothing at the moment. i18n-tasks 2.0 removed what 1.x deprecated: see [UPGRADING.md](UPGRADING.md), and the [list in 1.4.0](https://github.com/glebm/i18n-tasks/blob/v1.4.0/DEPRECATIONS.md).

## To deprecate

Nothing at the moment. List here what should be deprecated but cannot warn yet, e.g. because templates that apps copied call it, with its replacement. Deprecate it in a minor release before a major one, and move it to the table above.

## Notes for the next major release

`missing_keys`, `unused_keys` and `inconsistent_interpolations` stay as errors that name the replacement (`lib/i18n/tasks/removed_methods.rb`), because specs that apps copied from the templates before v1.3.0 call them. The settings that 2.0 removed stop with an error too (`lib/i18n/tasks/used_keys.rb`). Both can go in 3.0.

Proposed: warn once when Prism cannot resolve a relative key, e.g. in a cell or a controller concern. It is skipped silently today.

When you add a `warn_deprecated` or `warn_deprecated_method` call, add a row here; `spec/deprecations_doc_spec.rb` checks that each call has one. If users must act on it, add a step to [UPGRADING.md](UPGRADING.md), which the gem includes. When releasing, replace "Unreleased" with the version. When releasing a major version, remove what the table lists and its rows. What "To deprecate" lists is removed only in a major release after one that has printed its warning.
