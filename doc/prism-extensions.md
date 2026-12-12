# Extending the Prism scanner

Status: proposal, partly implemented (see [Implementation status](#implementation-status)).

The plan is to make Prism the default Ruby scanner and later drop the whitequark/parser gem. The parser-based
scanner has three extension points, all built on Parser AST nodes:

1. `search.ast_matchers`: classes subclassing `I18n::Tasks::Scanners::AstMatchers::BaseMatcher` and implementing
   `convert_to_key_occurrences(send_node, method_name, location:)` on Parser `send` nodes. Also added with
   `I18n::Tasks.add_ast_matcher`.
2. `search.receiver_messages`: `[receiver, message]` pairs, where the receiver is a Parser `AST::Node`.
3. Custom scanners (`search.scanners`, `I18n::Tasks.add_scanner`).

Before this change, all of (1) and (2) were silently ignored with `prism:` set.

This document proposes how each maps to Prism, with a deprecation path that keeps configs working for as long as the
parser gem is around. The aim is a small, stable API rather than a framework.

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
Both can be served without exposing Prism nodes. A Prism matcher API is still worth having for the long tail (such
as the `default_i18n_subject`/`human_attribute_name` kind of rule for other libraries), but it can be small.

## Built-in matchers

| Matcher                     | `prism: "rails"`                                                  | `prism: "ruby"`                                  |
|-----------------------------|-------------------------------------------------------------------|--------------------------------------------------|
| `RailsModelMatcher`         | No-op: the visitor handles `human_attribute_name` and `model_name.human`, including `self.class` and calls inside the model | Uses `PrismMatchers::RailsModelMatcher`, which finds the same keys for calls on a constant |
| `DefaultI18nSubjectMatcher` | No-op: the visitor handles `default_i18n_subject` (and `mail` without `subject:`) in `*Mailer` classes | Warns: relative keys in mailers need the Rails mode |
| `MessageReceiversMatcher` subclasses that set their own receivers and message | Read as `receiver_messages` entries | Same |

No warning is logged for the no-ops.

Differences from the parser scanner, kept as they are:

- Prism's `RailsModelMatcher` output matches the Prism Rails mode, not the parser matcher: `model_name.human`
  gives `activerecord.models.user.one` (or `.other` for `count:` > 1) with `activerecord.models.user` as a
  candidate key, and `human_attribute_name(:name)` has `attributes.name` as a candidate key.
- The parser `DefaultI18nSubjectMatcher` resolves `.subject` from the file path anywhere (e.g. in a module included in
  mailers); Prism only in classes named `*Mailer`.

## `receiver_messages` without Parser nodes

A receiver is written as:

- `nil` (`null` in YAML): a call without a receiver, e.g. `t(".key")`. Relative keys work as with `t`.
- a constant name, e.g. `"I18n"`, `"::I18n"`, `"Foo::Bar"`. A name matches the receiver as written, like the Parser
  node did: `"I18n"` matches `I18n.t` but not `::I18n.t`.
- *(deprecated)* a Parser `const` node, read as the equivalent name while the parser gem is a dependency.

The message is a Symbol or a String. This makes it possible to configure `receiver_messages` in YAML:

```yaml
search:
  receiver_messages:
    - [null, t]
    - [I18n, t]
    - ["::I18n", t]
    - [It, it]
```

The default is `t`, `t!`, `translate`, `translate!` on `nil`, `"I18n"` and `"::I18n"`
(`I18n::Tasks::Scanners::ReceiverMessages::DEFAULT`).

Only constants and no receiver are supported. Prism warns about and ignores entries with other receivers, such as a
Parser `send` node. A receiver like `self` or `helpers` could be added as a reserved string later if anyone needs it.

Behaviour notes:

- Both scanners accept the new form. The parser scanner converts names to Parser nodes.
- A call that has a configured name but another receiver, e.g. `Service.translate(...)`, is now treated like any
  other call by the Prism scanner, so translation calls in its arguments are found (as the parser scanner does).
- `receiver_messages` also applies to `i18n-tasks-use` magic comments.
- *Divergence:* the parser scanner ignores `ast_matchers` when `receiver_messages` is set. The Prism scanner uses
  both, and keeps its Rails rules. See [open questions](#open-questions).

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
- `match(node)` receives a `Prism::CallNode` and returns `nil`, one `Match`, or an Array of them.
- Helpers: `arguments(node)` (the same argument reading as `t` calls: literals as values, values that cannot be
  read statically as nil, in their place), `literal_string(value)`, `constant_name(node)` (`"Foo::Bar"`, `"::I18n"`, or nil), and
  `translation(key, options: {}, candidate_keys: [])`, which builds a `Match`.
- `Match` is `Struct(:key, :options, :candidate_keys)`. The visitor turns each into the same `TranslationCall` a `t`
  call produces at that node, so:
  - a key starting with `.` is relative and resolved like `t(".key")` at the same place: views, partials, view
    components, controller actions (with candidate keys for parent paths), mailers, and actions using a
    `before_action` method;
  - the `"scope"` option is applied, and the key is dropped if the scope cannot be read;
  - `candidate_keys` are reported like those of `human_attribute_name`.
- The visitor consults matchers only for calls that are not translation calls (`receiver_messages`) and not handled
  by the built-in Rails rules (`before_action`, `human_attribute_name`, `model_name.human`, `mail`,
  `default_i18n_subject`). This prevents duplicate occurrences, and lets ports of built-in matchers be listed in
  either mode. Nested calls (the call's arguments and block) are still visited.
- Matchers also run on the code in `i18n-tasks-use` magic comments.
- Registration reuses `ast_matchers` (and `I18n::Tasks.add_ast_matcher`): the scanner tells the two kinds apart by
  their base class. The parser scanner skips Prism matchers with a warning, and the Prism scanner skips parser matchers
  with a warning, so one list works in both modes during the transition, and nothing needs renaming at removal.

`PrismMatchers::RailsModelMatcher` is the built-in example.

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

- Prism honours `receiver_messages`, in the new form and the AST-node form.
- Prism matchers in `ast_matchers`; legacy built-ins and `MessageReceiversMatcher` subclasses mapped as above.
- With `prism:` set, a warning (once per process) for each extension the Prism scanner ignores: parser matchers,
  `DefaultI18nSubjectMatcher` in Ruby mode, unsupported `receiver_messages` receivers. Without `prism:`, a warning
  for Prism matchers (which the parser scanner cannot run).

**When Prism becomes the default (a later minor):**

- `[DEPRECATED]` warnings for: `AST::Node` receivers in `receiver_messages`; `AstMatchers::BaseMatcher` subclasses,
  including `MessageReceiversMatcher` subclasses (suggesting a `receiver_messages` entry); the `prism:` value `false`/
  unset as an explicit opt-out of Prism, if there is one.
- Built-in `AstMatchers::RailsModelMatcher` and `DefaultI18nSubjectMatcher` names keep working without warning:
  they are in many configs and cost nothing to keep as aliases.
- The config template lists `PrismMatchers` only.

**Major (parser removed):**

- Remove `AstMatchers::BaseMatcher`, `MessageReceiversMatcher`, `RubyAstCallFinder`, the parser code paths in
  `RubyScanner`/`ErbAstScanner`, and the `i18n-tasks-skip-prism` magic comment.
- `AST::Node` receivers and parser matchers become a configuration error naming the replacement.
- Keep `AstMatchers::RailsModelMatcher` / `DefaultI18nSubjectMatcher` as constants for the Prism equivalents
  (or accept the names in config only).

## Open questions

1. **`receiver_messages` with `ast_matchers`.** The parser scanner drops `ast_matchers` (including `RailsModelMatcher`)
   when `receiver_messages` is set; Prism uses both. Keep the Prism behaviour (proposed), or match the parser?
2. **`"I18n"` vs `"::I18n"`.** Names match as written, like Parser nodes. Should `"I18n"` also match `::I18n`
   (simpler to configure; Rails' own constant lookup would treat them the same in nearly all code)?
3. **Registration key.** Reuse `ast_matchers` for Prism matchers (proposed), or add `prism_matchers` /
   `I18n::Tasks.add_prism_matcher` and deprecate `ast_matchers` with the parser?
4. **Should matchers see calls handled by built-in rules?** Proposed: no, to avoid duplicates. The alternative is to
   consult them for every call and let them opt out.
5. **Context for matchers.** Is resolving relative keys from the visitor enough, or do matchers need the current
   class/method (e.g. for `self.class.human_attribute_name`-style rules)? Exposing it fixes the visitor's internal
   structure as API.
6. **`DefaultI18nSubjectMatcher` in Ruby mode / outside `*Mailer` classes.** Accept the narrower Prism behaviour, or
   make the Prism mailer rules detect mailers by superclass or path (`app/mailers/`)?
7. **Warning level.** Warnings are `[WARN]` once per process. Should they be `[DEPRECATED]` already, or silenceable?

## Implementation status

Implemented, with specs in `spec/prism_extensions_spec.rb`:

- `I18n::Tasks::Scanners::ReceiverMessages`: reading receivers as names, `nil` or Parser `const` nodes; used by
  both scanners.
- The Prism visitor honours `receiver_messages` (calls, relative keys, magic comments).
- `PrismMatchers::BaseMatcher`, `PrismMatchers::Match` and `PrismMatchers::RailsModelMatcher`, registered via
  `ast_matchers`.
- Mapping of the built-in and `MessageReceiversMatcher`-based `ast_matchers` to Prism, and the warnings.

Only designed: the `[DEPRECATED]` warnings and removals of the later releases, and the README/wiki changes for custom
scanners.
