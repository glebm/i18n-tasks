# Extending the Prism scanner

Status: implemented for the next minor release, except the later deprecations (see
[Deprecation path](#deprecation-path)).

The plan is to make Prism the default Ruby scanner and later drop the whitequark/parser gem. The parser-based
scanner has three extension points, all built on Parser AST nodes:

1. `search.ast_matchers`: classes subclassing `I18n::Tasks::Scanners::AstMatchers::BaseMatcher` and implementing
   `convert_to_key_occurrences(send_node, method_name, location:)` on Parser `send` nodes. Also added with
   `I18n::Tasks.add_ast_matcher`.
2. `search.receiver_messages`: `[receiver, message]` pairs, where the receiver is a Parser `AST::Node`.
3. Custom scanners (`search.scanners`, `I18n::Tasks.add_scanner`).

Before this change, all of (1) and (2) were silently ignored with `prism:` set.

The Prism scanner has one extension point for (1) and (2): **matchers**. A matcher gets a `Prism::CallNode` and
returns the keys the call uses. Translation calls themselves (`t`, `I18n.t`, …) are found by a built-in matcher,
`TranslateMatcher`, and a project's own translation methods are subclasses of it. There is no separate
`receiver_messages` setting for Prism. The aim is a small, stable API rather than a framework.

[skills/i18n-tasks-prism-matcher/SKILL.md](../skills/i18n-tasks-prism-matcher/SKILL.md) is an agent skill for
writing a matcher, with the steps and checks below.

## How the extension points are used

From a sample of the public `config/i18n-tasks.yml` files GitHub code search returns for `ast_matchers` (100 of
~170 results), and Ruby code search for `BaseMatcher`, `MessageReceiversMatcher`, `convert_to_key_occurrences`,
`receiver_messages`, `RubyScanner` and `FileScanner` outside of i18n-tasks and its forks:

- **`ast_matchers` lists only the built-in matchers.** `DefaultI18nSubjectMatcher` (Mastodon and its forks,
  gather-community, …) and `RailsModelMatcher` (otwarchive, puzzle/skills, betagouv/acces-cible, …), often both, as
  in the config template. Most configs that mention them, e.g. openstreetmap-website, avo, lago-api,
  govuk-forms and Energy-Sparks, have the template's commented-out `add_ast_matcher` line.
- **One custom matcher found:** thewca/worldcubeassociation.org subclasses `MessageReceiversMatcher` to treat
  `I18nUtils.optional_t(key)` as a translation call, registered with `I18n::Tasks.add_ast_matcher 'OptionalTMatcher'`:

  ```ruby
  class OptionalTMatcher < I18n::Tasks::Scanners::AstMatchers::MessageReceiversMatcher
    def initialize(scanner:)
      super(scanner: scanner, receivers: [::AST::Node.new(:const, [nil, :I18nUtils])], message: :optional_t)
    end
  end
  ```

  This is a `receiver_messages` entry in disguise; there are no direct subclasses of `BaseMatcher` in the results.
- **`receiver_messages` has no users in the code search results** outside of i18n-tasks: it can only be written in
  Ruby (Parser nodes cannot be written in YAML), and it replaces the default `t`/`I18n.t` calls and all of
  `ast_matchers`, which makes it awkward to use.
- **Custom scanners don't use Parser.** The ones found (worldcubeassociation.org, decko, codeocean, codeharbor,
  search-gov, inertia_i18n, marriage-booklet, e2e-tester, …) subclass `FileScanner` and use regular expressions,
  `OccurrenceFromPosition` and `RelativeKeys`. One project (e2e-tester) prepends a module overriding `absolute_key`
  on `RubyAstScanner`. None subclass `RubyScanner` to reach the Parser AST.

So almost all real-world use is (a) the two built-in matchers, and (b) "also treat `X.foo(key)` as `t(key)`".
Both are matchers in the Prism scanner: (a) are built in, and (b) is a three-line subclass of `TranslateMatcher`.

## Built-in matchers

| Matcher                     | `prism: "rails"`                                                  | `prism: "ruby"`                                  |
|-----------------------------|-------------------------------------------------------------------|--------------------------------------------------|
| `PrismMatchers::TranslateMatcher` | Always runs: `t`, `t!`, `translate`, `translate!` without a receiver or on `I18n` | Same |
| `AstMatchers::RailsModelMatcher` | No-op: the visitor handles `human_attribute_name` and `model_name.human`, including `self.class`, calls inside the model and STI | Uses `PrismMatchers::RailsModelMatcher`, which finds the same keys for calls on a constant (without STI) |
| `AstMatchers::DefaultI18nSubjectMatcher` | No-op: the visitor handles `default_i18n_subject` (and `mail` without `subject:`) in `*Mailer` classes | Warns: relative keys in mailers need the Rails mode |

No warning is logged for the no-ops. Any other parser matcher, including `MessageReceiversMatcher` subclasses, is
ignored by the Prism scanner with a warning that names the Prism base class to port it to.

Differences from the parser scanner, kept as they are:

- Prism's `RailsModelMatcher` output matches the Prism Rails mode, not the parser matcher: `model_name.human`
  gives `activerecord.models.user.one` (or `.other` for `count:` > 1) with `activerecord.models.user` as a
  candidate key, `human_attribute_name(:name)` has `attributes.name` as a candidate key, and dotted attributes are
  split like Rails does (`"a.b.c"` gives `activerecord.attributes.user/a/b.c`).
- The parser `DefaultI18nSubjectMatcher` resolves `.subject` from the file path anywhere (e.g. in a module included in
  mailers); Prism only in classes named `*Mailer`.

## Translation calls

`PrismMatchers::TranslateMatcher` finds `t`, `t!`, `translate` and `translate!` without a receiver, or on `I18n` or
`::I18n`. For a project's own translation methods, subclass it and set `messages` and `receivers`:

```ruby
# The parser scanner's OptionalTMatcher above, ported:
class OptionalTMatcher < I18n::Tasks::Scanners::PrismMatchers::TranslateMatcher
  def messages = %i[optional_t]
  def receivers = ["I18nUtils"]
end
```

```yaml
search:
  prism: "rails"
  ast_matchers:
    - OptionalTMatcher
```

- `receivers` are constant names, or `nil` for a call without a receiver. A name matches with or without a leading
  `::`: `"I18n"` matches `I18n.t` and `::I18n.t`.
- The first argument is the key and the keyword arguments are the options, as for `t`. Calls without a receiver
  resolve relative keys (`it(".title")`); calls on a receiver do not (`I18n.t(".title")` is the key `title`).
- The built-in `TranslateMatcher` always runs, so a subclass adds calls; it does not replace `t`.
- Magic comments (`# i18n-tasks-use it("key")`) use the same matchers.
- A call with a configured name but another receiver, e.g. `Service.translate(...)`, is not a translation call, and
  translation calls in its arguments are found.

`search.receiver_messages` stays as it is for the parser scanner. The Prism scanner does not read it, and logs a
warning pointing to `TranslateMatcher` when it is set. It had no users in the code search above.

## Prism matcher API

```ruby
class PageTitleMatcher < I18n::Tasks::Scanners::PrismMatchers::BaseMatcher
  # The method names to look at; nil (the default) for every call.
  def messages
    %i[page_title]
  end

  # @param node [Prism::CallNode]
  # @return [nil, Match, Array<Match>]
  def match(node)
    return unless node.receiver.nil?

    args, keywords = arguments(node)          # literals as Ruby values, keyword names as Strings
    key = literal_string(args.first)          # String/Symbol/Integer literal or nil
    translation(key, options: keywords.slice("scope")) if key
  end
end
```

```yaml
search:
  prism: "rails"
  ast_matchers:
    - PageTitleMatcher
```

- `BaseMatcher.new(scanner:)`, as for parser matchers; `scanner.config` gives the search config (e.g. `strict`).
- `messages` returns method names as Symbols or Strings, or `nil` for every call. It is read once, when the scanner
  is set up; anything else raises an `ArgumentError` naming the matcher.
- `match(node)` receives a `Prism::CallNode` and returns `nil` (or `false`), one `Match`, or an Array of them.
  Anything else raises an `ArgumentError` naming the matcher, so a mistake fails the scan instead of losing keys
  silently.
- Helpers: `arguments(node)` (the same argument reading as `t` calls: literals as values, values that cannot be
  read statically as nil, in their place), `literal_string(value)`, `constant_name(node)` (`"Foo::Bar"`, `"::I18n"`,
  or nil), and `translation(key, options: {}, candidate_keys: [])`, which builds a `Match`.
- `translation` takes a String or Symbol key, and raises for anything else, and for candidate keys of a relative
  key (which the visitor could not resolve).
- The visitor turns each `Match` into the same `TranslationCall` a `t` call produces at that node, so:
  - a key starting with `.` is relative and resolved like `t(".key")` at the same place: views, partials, view
    components, controller actions (with candidate keys for parent paths), mailers, and actions using a
    `before_action` method;
  - the `"scope"` option is applied, and the key is dropped if the scope cannot be read;
  - `candidate_keys` are reported like those of `human_attribute_name`.
- Matchers also run on the code in `i18n-tasks-use` magic comments.
- Registration reuses `ast_matchers` (and `I18n::Tasks.add_ast_matcher`): the scanner tells the two kinds apart by
  their base class. The parser scanner skips Prism matchers with a warning, and the Prism scanner skips parser matchers
  with a warning, so one list works in both modes during the transition, and nothing needs renaming at removal.

### Order

For each method call, the Prism scanner asks, in this order:

1. The built-in `TranslateMatcher`.
2. In Rails mode, the built-in Rails rules (`before_action`, `human_attribute_name`, `model_name.human`, `mail`,
   `default_i18n_subject`).
3. The matchers in `ast_matchers`: first those whose `messages` include the method name, then those with `messages`
   `nil`, each in the order listed.

The first that matches claims the call, and later ones are not asked. This prevents duplicate occurrences, and lets
ports of built-in matchers be listed in either mode. The arguments and block of a call claimed by a matcher are
still visited, so `page_title(t(".a"))` finds both keys, and in a controller an action that calls a method of the
controller still gets that method's keys. Calls the built-in Rails rules handle are an exception: their arguments
and block are not visited (except for `before_action`).

Deliberately not in the API:

- No access to the visitor's context (current class, method, path). Matchers return relative keys and the visitor
  resolves them; this keeps the visitor's internals (`Root`, `ParsedClass`, …) private and free to change.
- No occurrence or location building: the visitor uses the call node's location.
- No hook for non-call nodes. All matchers seen so far match calls.

## Custom scanners

`FileScanner` subclasses with their own `scan_file` (the common case) are unaffected.

Subclasses of `RubyScanner` or `ErbAstScanner` that override Parser-specific methods
(`ast_to_occurences`, `path_to_ast_and_comments`, `setup_ast_matchers`, …) stop working when the parser gem is
removed. None were found in public code; the README and wiki should point such scanners to `FileScanner`, or to a
Prism matcher. `RelativeKeys#absolute_key` and `OccurrenceFromPosition` stay as public helpers for custom scanners.

## Deprecation path

**Next minor (this change):**

- Prism matchers in `ast_matchers`, and `TranslateMatcher` for translation methods. Legacy built-in matchers are
  mapped as above.
- With `prism:` set, a warning (once per process) for each extension the Prism scanner ignores: `receiver_messages`,
  parser matchers (including `MessageReceiversMatcher` subclasses), and `DefaultI18nSubjectMatcher` in Ruby mode.
  Without `prism:`, and on files read with `i18n-tasks-skip-prism`, a warning for Prism matchers, which the parser
  scanner cannot run.

**When Prism becomes the default (a later minor):**

- `[DEPRECATED]` warnings for `receiver_messages` and `AstMatchers::BaseMatcher` subclasses, including
  `MessageReceiversMatcher` subclasses, each naming the Prism replacement; and for the `prism:` value `false`/unset
  as an explicit opt-out of Prism, if there is one.
- Built-in `AstMatchers::RailsModelMatcher` and `DefaultI18nSubjectMatcher` names keep working without warning:
  they are in many configs and cost nothing to keep as aliases.
- The config template lists `PrismMatchers` only.

**Major (parser removed):**

- Remove `receiver_messages`, `AstMatchers::BaseMatcher`, `MessageReceiversMatcher`, `RubyAstCallFinder`, the parser
  code paths in `RubyScanner`/`ErbAstScanner`, and the `i18n-tasks-skip-prism` magic comment.
- `receiver_messages` and parser matchers become a configuration error naming the replacement.
- Keep `AstMatchers::RailsModelMatcher` / `DefaultI18nSubjectMatcher` as constants for the Prism equivalents
  (or accept the names in config only).

## Open questions

1. **Registration key.** Reuse `ast_matchers` for Prism matchers (proposed), or add `prism_matchers` /
   `I18n::Tasks.add_prism_matcher` and deprecate `ast_matchers` with the parser?
2. **Context for matchers.** Is resolving relative keys from the visitor enough, or do matchers need the current
   class/method (e.g. for `self.class.human_attribute_name`-style rules)? Exposing it fixes the visitor's internal
   structure as API.
3. **`DefaultI18nSubjectMatcher` in Ruby mode / outside `*Mailer` classes.** Accept the narrower Prism behaviour, or
   make the Prism mailer rules detect mailers by superclass or path (`app/mailers/`)?
4. **Warning level.** Warnings are `[WARN]` once per process. Should they be `[DEPRECATED]` already, or silenceable?
5. **Nested calls of the Rails rules.** Should the arguments and block of calls the Rails rules handle be visited,
   e.g. `t(".body")` inside `mail(to: …) { … }`? That would find more keys in existing projects.
