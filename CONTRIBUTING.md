# Contributing

## Development

- Install dependencies with `bundle install`.
- Run the tests with `bundle exec rspec`.
- CI fails when line or branch coverage drops below the minimum in `spec/spec_helper.rb`. Check it with
  `COVERAGE=1 CI=1 bundle exec rspec`, without translation API keys set.
- Optionally, install the [Overcommit](https://github.com/sds/overcommit) hooks with `bundle exec overcommit --install`.
  To skip them for one commit, run `SKIP=RuboCop git commit` to skip a single hook, or `OVERCOMMIT_DISABLE=1 git commit` to skip all of them.

## Release notes

Every user-visible change adds an entry under `## Unreleased` in [CHANGES.md](CHANGES.md), in the same pull request.
On release, the heading becomes `## vX.Y.Z`, and the section is copied as-is into the GitHub release.

When a change deprecates something, i.e. adds a `warn_deprecated` or `warn_deprecated_method` call, add a row to
[DEPRECATIONS.md](DEPRECATIONS.md). When releasing a major version, remove what its table lists, and its rows. What its
"To deprecate" section lists is deprecated in a minor release first, and removed only in a major release after that.

### Sections

Use only the sections a release needs, in this order:

1. `### Highlights`: up to five lines on what most users will notice, kept up to date in `## Unreleased`. Each
   summarizes entries below; repeat the link when there is a single one.
2. `### Upgrading`: anything users must act on after upgrading, such as files to restore or config to change.
   Say who is affected, what to do, and how to keep the old behaviour if possible.
3. `### Added`: new commands, options, translators and scanner support.
4. `### Changed`: intended changes in output or defaults on a project that did not change.
5. `### Fixed`: bug fixes and crash fixes.
6. `### Performance`

A change that both fixes a bug and needs action from users goes under _Fixed_, with a line under _Upgrading_ that links to it.

### Entries

- Lead with one sentence that says what users will see, in the present tense:
  "`prune` keeps comments", not "Fixed a bug in prune" or "Refactored the tree walker".
- Name commands, config keys and code in backticks, exactly as users type them.
- Start Prism-only entries with `Prism:`, and ERB-only entries with `ERB:`.
- End the entry with its links: `[#123](https://github.com/glebm/i18n-tasks/pull/123)`.
  Link the issue when there is one, and the pull request otherwise.
- Before adding an entry, look for one on the same feature or theme, such as keys with a dot in a segment or the
  Prism scanner. Add a sub-bullet to it, and its link to the end of its first line, instead of a new entry.
- Put any further detail in sub-bullets, one fact each. Add them only when users need them to understand or upgrade;
  the linked issue holds the rest.
- Do not edit the entries of released versions, except to fix typos and broken links.
