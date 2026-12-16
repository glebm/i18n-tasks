# AGENTS.md

Guidance for coding agents working on i18n-tasks. [CONTRIBUTING.md](CONTRIBUTING.md) holds the rules for people and
agents alike, such as how to write a CHANGES.md entry; this file adds what an agent tends to get wrong.

## Before opening a pull request

- Run `bundle exec rspec` and `bundle exec rubocop`. Both must pass.
- CI also runs the specs on JRuby. Avoid code that depends on object identity of strings or files, or on how paths
  are spelled (e.g. compare expanded paths, not the strings a glob returned). JRuby opens `link/../x` without
  following the symlink first, unlike MRI.
- Custom data adapters may use paths that are not files on disk. Do not call `File.stat`, `File.realpath` or similar
  on a data path without a fallback for when it fails.
- New specs must fail on `main`; a spec that only pins current behaviour says so in its description or a comment.
  For a spec that guards a safety property (e.g. a write command never drops a key), break the code on purpose and
  check that the spec fails.
- Spec files mirror `lib/i18n/tasks/` without that prefix: the spec of `lib/i18n/tasks/data/tree/node.rb` is
  `spec/data/tree/node_spec.rb`. A spec of a whole area goes in that area's directory under a descriptive name (e.g.
  `spec/data/multi_locale_files_spec.rb`, `spec/used_keys/`), command specs in `spec/commands/`, and specs that cut
  across areas at the top level. Name a spec after what it tests, not after the pull request that added it.
- A spec group that needs an app on disk declares its files with `in_test_app(...)` (or `in_test_app { ... }` when
  they depend on `let`s), from [spec/support/test_codebase.rb](spec/support/test_codebase.rb).
- Specs test through the public API. A spec that guards memory or identity (the stored locale trees stay unchanged,
  nodes keep no derived state, files are read and the source scanned once) goes in [spec/invariants/](spec/invariants),
  and reads the trees' internals only through [spec/support/stored_trees.rb](spec/support/stored_trees.rb). When a
  refactor changes what these specs read, update that helper rather than the specs.
- Any change to command output, including a removed or reworded warning, goes to the maintainer before it is
  pushed, and gets a CHANGES.md entry.
- [spec/commands/golden_spec.rb](spec/commands/golden_spec.rb) runs every command on the app in
  [spec/golden/app/](spec/golden/app) and compares its output and written files with `spec/golden/commands/`. Run
  `UPDATE_GOLDEN=1 bundle exec rspec spec/commands/golden_spec.rb` only for a change meant to alter output, and
  explain every changed line of the golden files in the pull request.
- CI fails when line or branch coverage drops below the minimum in [spec/spec_helper.rb](spec/spec_helper.rb). Check
  with `COVERAGE=1 CI=1 bundle exec rspec` with no translation API keys set, and raise the minimum when a change adds
  coverage, against that run's figures, not the CI log's: CI on this repository runs the real Google Translate specs,
  which forks skip.
- Every user-visible change adds an entry under `## Unreleased` in [CHANGES.md](CHANGES.md), following
  [CONTRIBUTING.md](CONTRIBUTING.md#release-notes).
- Open pull requests as drafts. Push new commits instead of force-pushing, unless asked to rewrite history.
- When a pull request is stacked on another one and the base merges, rebase onto or merge `main` before asking for
  review again.

## Review

Before a pull request is marked ready, review it in a separate, fresh session with high effort, so the review does
not share the context of the session that wrote the change. After fixing what it finds, review again the same way.
Repeat until a review finds nothing worth fixing.

## Checking against real applications

The spec suite does not cover the size and shape of real locale data. For a change to a command, to scanning, or to
how data is read, written or held in memory, run the changed commands on local clones of real Rails apps, both on
`main` and on the branch:

- [Mastodon](https://github.com/mastodon/mastodon)
- [otwarchive](https://github.com/otwcode/otwarchive)
- [Discourse](https://github.com/discourse/discourse)
- [Forem](https://github.com/forem/forem)
- [Decidim](https://github.com/decidim/decidim)
- [OpenProject](https://github.com/opf/openproject)

Run the gem from the checkout under test, e.g. `ruby -I /path/to/i18n-tasks/lib /path/to/i18n-tasks/bin/i18n-tasks
missing` from the app's directory, and measure with `/usr/bin/time -l` (macOS) or `/usr/bin/time -v` (Linux).

- Output must be byte-identical to `main`, unless the change is meant to alter it. Compare with `diff` or `cmp`,
  and explain every difference.
- Peak memory and wall time must be at or below `main`. Run each a few times and compare the median.
- Peak memory is noisy: on Mastodon, `add-missing` on `main` alone ranged from 720 to 999 MB between runs. Before
  calling a difference a regression, compare `GC.stat` allocations (`total_allocated_objects`) and live slots
  (`heap_live_slots`) between `main` and the branch.
- Report the numbers per app and command in the pull request, e.g. as a table of `main` against the branch.

[benchmarks/](benchmarks) has synthetic benchmarks (`bundle exec ruby benchmarks/run_all.rb --compare`); they help,
but do not replace the runs above.

## Memory

Locale data on large apps holds hundreds of thousands of nodes, so per-node memory matters.

- Do not cache derived values, such as a node's full key or its key path, on stored tree nodes. Compute them while
  walking the tree. Caching them on every node once added 20–30% to peak memory on real apps.
- Prefer walking a tree once over building intermediate trees or arrays of every key.

## Deprecations

Do not remove or change public behaviour in a minor release. Deprecate it instead:

- Keep the old method, option or config key working, and print a warning with `warn_deprecated`, or
  `warn_deprecated_method` for a method, once per process.
- The warning names the exact replacement, and the replacement must give the same results as the deprecated call.
  Add a spec that the deprecated call warns once and returns what the replacement returns.
- Add a row to [DEPRECATIONS.md](DEPRECATIONS.md) and an entry to CHANGES.md, as
  [CONTRIBUTING.md](CONTRIBUTING.md#release-notes) says. `spec/deprecations_doc_spec.rb` fails when a warning has no
  row. The deprecated code and its row are removed in the next major release.
- Change existing specs to call the replacement, so the suite prints no deprecation warnings. Only the specs of the
  deprecation itself call the deprecated code.

## Extension points

Users plug their own code into i18n-tasks: custom data adapters (`data.adapter`), translator backends, scanners
and custom tasks. A change must keep what these receive and return the same as on `main`: the same
classes, method names and arguments. Internal refactors that change these shapes need an adapter at the boundary,
and a spec that runs a minimal custom implementation through the changed code path.
