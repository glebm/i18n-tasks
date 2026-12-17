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

The Prism scanner has one extension point, `search.extensions`: a list of classes, each a matcher, a key scope, or
both.

- **Matchers**, for (1) and (2). A matcher gets a `Prism::CallNode` and a context (the file, class and method around
  the call) and returns the keys the call uses. Translation calls themselves (`t`, `I18n.t`, …) are found by a
  built-in matcher, `TranslateMatcher`, and a project's own translation methods are subclasses of it. There is no
  separate `receiver_messages` setting for Prism.
- **Key scopes** say what a relative key (`t(".title")`) is relative to in a file, class or method. The Rails mode's
  rules for views, ViewComponent, controllers and mailers are built-in key scopes, written with the same API. Cells,
  or components in another folder, are a key scope in the project. They replace `search.relative_roots`, which the
  Prism scanner does not read.

A class can be both, e.g. for cells: a matcher for a cell helper and a key scope for the cell's relative keys.

The aim is a small, stable API rather than a framework.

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
| `AstMatchers::RailsModelMatcher` | No-op: the visitor handles `human_attribute_name` and `model_name.human`, including `self.class`, calls inside the model and STI. A matcher can replace it for some models, see [ActiveModel attributes](#activemodel-attributes-attrjson) | Warns: model translations need the Rails mode |
| `AstMatchers::DefaultI18nSubjectMatcher` | No-op: the visitor handles `default_i18n_subject` (and `mail` without `subject:`) in `*Mailer` classes | Warns: relative keys in mailers need the Rails mode |

No warning is logged for the no-ops. Any other parser matcher, including `MessageReceiversMatcher` subclasses, is
ignored by the Prism scanner with a warning that names the Prism base class to port it to.

Differences from the parser scanner, kept as they are:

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
  extensions:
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
class PageTitleMatcher < I18n::Tasks::Scanners::PrismMatchers::Extension
  # The method names to look at; nil (the default) for every call.
  def messages
    %i[page_title]
  end

  # @param node [Prism::CallNode]
  # @param context [I18n::Tasks::Scanners::PrismMatchers::Context]
  # @return [nil, Match, Array<Match>]
  def match(node, context)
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
  extensions:
    - PageTitleMatcher
```

- `Extension.new(scanner:)`, as for parser matchers; `scanner.config` gives the search config (e.g. `strict`).
- `messages` returns method names as Symbols or Strings, or `nil` for every call. It is read once, when the scanner
  is set up; anything else raises an `ArgumentError` naming the matcher.
- `match(node, context)` receives a `Prism::CallNode` and a `Context`, and returns `nil` (or `false`), one `Match`,
  or an Array of them. Anything else raises an `ArgumentError` naming the matcher, so a mistake fails the scan
  instead of losing keys silently.
- The `Context` (`PrismMatchers::Context`) tells where the call is: `file_path`, `template?` (not a `.rb` file),
  `rails?`, `class_name` (e.g. `"Admin::UsersController"`, with the modules around it), `class_path`
  (`["admin", "users_controller"]`), `superclass_name` (as written), `method_name` and `private_method?`. For model
  rules it resolves models as the Rails rules do: `model_key(node)` (`"admin/user"` for `User` inside
  `module Admin`, or the current class for `nil` and `self`), `model_ancestors(model_key)` (superclasses in the
  scanned files, for STI) and `model_includes(model_key)` (the modules the model and its superclasses `include`).
  The scanner reuses one context for every call, so read what you need and do not keep it.
- Helpers: `arguments(node)` (the same argument reading as `t` calls: literals as values, values that cannot be
  read statically as nil, in their place), `literal_string(value)`, `constant_name(node)` (`"Foo::Bar"`, `"::I18n"`,
  or nil), and `translation(key, options: {}, candidate_keys: [])`, which builds a `Match`.
- `translation` takes a String or Symbol key, and raises for anything else, and for candidate keys of a relative
  key (which the visitor could not resolve).
- The visitor turns each `Match` into the same `TranslationCall` a `t` call produces at that node, so:
  - a key starting with `.` is relative and resolved like `t(".key")` at the same place, by the
    [key scopes](#key-scopes): views, partials, view components, controller actions (and the controller), mailers,
    actions using a `before_action` method, and the project's own key scopes;
  - the `"scope"` option is applied, and the key is dropped if the scope cannot be read;
  - `candidate_keys` are reported like those of `human_attribute_name`.
- Matchers also run on the code in `i18n-tasks-use` magic comments.

### Order

For each method call, the Prism scanner asks, in this order:

1. The built-in `TranslateMatcher`.
2. The matchers in `extensions`: first those whose `messages` include the method name, then those with `messages`
   `nil`, each in the order listed.
3. In Rails mode, the built-in Rails rules (`before_action`, `human_attribute_name`, `model_name.human`, `mail`,
   `default_i18n_subject`).

The first that matches claims the call, and later ones are not asked. This prevents duplicate occurrences, and lets
a matcher replace a Rails rule for the calls it claims, e.g. `human_attribute_name` of ActiveModel classes. A matcher
that returns `nil` leaves the call to the Rails rules. The arguments and block of a call claimed by a matcher are
still visited, so `page_title(t(".a"))` finds both keys, and in a controller an action that calls a method of the
controller still gets that method's keys. Calls the built-in Rails rules handle are an exception: their arguments
and block are not visited (except for `before_action`).

Deliberately not in the API:

- No access to the visitor's tree (`Root`, `ParsedClass`, …): the `Context` gives what matchers and key scopes need,
  so the tree stays private and free to change.
- No occurrence or location building: the visitor uses the call node's location.
- No hook for non-call nodes. All matchers seen so far match calls.

### ActiveModel attributes (AttrJson)

`human_attribute_name` of an ActiveModel class, such as an AttrJson model, uses `activemodel.attributes`, and the
Rails rule reports `activerecord.attributes` ([#738](https://github.com/glebm/i18n-tasks/issues/738)). A matcher
claims those calls and leaves the others to the Rails rule:

```ruby
class AttrJsonMatcher < I18n::Tasks::Scanners::PrismMatchers::Extension
  def messages = %i[human_attribute_name]

  def match(node, context)
    model = context.model_key(node.receiver)
    return unless model && context.model_includes(model).include?("AttrJson::Model")

    args, = arguments(node)
    attribute = literal_string(args.first)
    return unless attribute

    keys = [model, *context.model_ancestors(model)].map { |key| "activemodel.attributes.#{key}.#{attribute}" }
    translation(keys.first, candidate_keys: [*keys.drop(1), "attributes.#{attribute}"])
  end
end
```

`AttrJsonModels::Foo::Bar.human_attribute_name(:attribute)` then uses
`activemodel.attributes.attr_json_models/foo/bar.attribute`, and `User.human_attribute_name(:name)` still uses
`activerecord.attributes.user.name`.

## Key scopes

A key scope says what a relative key is relative to. It gets the same `Context` as a matcher, for the place where
the key is used, and returns the scopes, most specific first, each a list of key parts; or `nil` when it does not
apply, to let the next key scope decide. An empty list means the key is not used.

```ruby
# Cells (cells-rails): Decidim::HeroCell and its templates in app/cells/decidim/hero/ resolve ".title" to
# "decidim.hero.title", as Cell::Translation does.
class CellKeyScope < I18n::Tasks::Scanners::PrismMatchers::Extension
  ROOT = %r{\A(?:.*/)?app/cells/}

  def scopes(context)
    return unless context.file_path&.match?(ROOT)

    if context.template?
      [template_path(context.file_path, ROOT)[0...-1]]
    elsif context.class_name&.end_with?("Cell")
      [class_path(context, suffix: "_cell")]
    else
      []
    end
  end
end
```

```yaml
search:
  prism: "rails"
  extensions:
    - CellKeyScope
```

- The same `Extension` base class as matchers, implementing `scopes` instead of `match`.
- Helpers: `template_path(file_path, root)` (the folders and the file name without extensions or the `_` of a
  partial, under `root`) and `class_path(context, suffix:)` (the class path without a suffix such as `"_cell"`).
- The key scopes in `search.extensions` are asked first, in the order listed. With `prism: "rails"`, the built-in
  ones follow, in `PrismMatchers::RailsKeyScopes`: `Views` (files under the last `app/views/`, outside classes),
  `ViewComponent` (classes under `app/components/` and their templates, including sidecar templates), `Controller`
  (`*Controller` classes: the action, then the controller, as Rails looks them up) and `Mailer` (`*Mailer`
  classes). With `prism: "ruby"`, only the configured ones are used.
- For ViewComponent in another folder, subclass `RailsKeyScopes::ViewComponent` and override `root`:

  ```ruby
  class FrontendComponentKeyScope < I18n::Tasks::Scanners::PrismMatchers::RailsKeyScopes::ViewComponent
    def root = %r{\A(?:.*/)?app/frontend/components/}
  end
  ```

- Relative keys in private methods of controllers and mailers are not resolved by the built-in key scopes: the
  actions that call those methods get their keys. In components they are, as ViewComponent resolves them in any
  method. A key scope of your own decides for itself.
- `context.class_path` follows `context.class_name`, so compact names count in full: `module Decidim::Conferences;
  class SpeakerCell` gives `["decidim", "conferences", "speaker_cell"]`.
- A result that is not `nil` or a list of key part lists raises an `ArgumentError`.

On Decidim, `CellKeyScope` finds 21 keys in cells and their templates, such as
`decidim.newsletter_templates.image_text_cta_settings_form.cta_url`, that the Prism scanner otherwise drops. Where
`relative_roots` read a cell method's key from the file and method name, e.g.
`decidim.conferences.conference_speaker_cell.personal_url.personal_website`, the key scope gives the key that
`Cell::Translation` looks up, `decidim.conferences.conference_speaker.personal_website`.

## Matchers and key scopes in one class

Matchers and key scopes are both subclasses of `PrismMatchers::Extension`, which has the helpers of both. To write a
matcher and a key scope in one class, implement `match` (with `messages`) and `scopes`. The scanner makes one instance per class and uses it as a matcher if the class implements `match`, and as
a key scope if it implements `scopes`. A class in `extensions` that is not an `Extension`, or implements neither,
raises an `ArgumentError`.

```ruby
# Cells: `cell_title(".title")` in a cell, and the relative keys of cells.
class CellExtension < I18n::Tasks::Scanners::PrismMatchers::Extension
  ROOT = %r{\A(?:.*/)?app/cells/}

  def messages = %i[cell_title]

  def match(node, _context)
    args, = arguments(node)
    key = literal_string(args.first)
    translation(key) if key
  end

  def scopes(context)
    return unless context.file_path&.match?(ROOT)

    context.class_name&.end_with?("Cell") ? [class_path(context, suffix: "_cell")] : []
  end
end
```

## Custom scanners

`FileScanner` subclasses with their own `scan_file` (the common case) are unaffected.

Subclasses of `RubyScanner` or `ErbAstScanner` that override Parser-specific methods
(`ast_to_occurences`, `path_to_ast_and_comments`, `setup_ast_matchers`, …) stop working when the parser gem is
removed. None were found in public code; the README and wiki should point such scanners to `FileScanner`, or to a
Prism matcher. `RelativeKeys#absolute_key` and `OccurrenceFromPosition` stay as public helpers for custom scanners.

## Deprecation path

**Next minor (this change):**

- `search.extensions` and `I18n::Tasks.add_extension` for Prism matchers and key scopes, and `TranslateMatcher` for
  translation methods. Prism extensions listed in `ast_matchers` (or added with `add_ast_matcher`) still run, with a
  `[DEPRECATED]` warning pointing to `extensions`. Legacy built-in matchers are
  mapped as above.
- With `prism:` set, a warning (once per process) for each extension the Prism scanner ignores: `receiver_messages`,
  parser matchers (including `MessageReceiversMatcher` subclasses), and `RailsModelMatcher` and
  `DefaultI18nSubjectMatcher` in Ruby mode.
  Without `prism:`, and on files read with `i18n-tasks-skip-prism`, a warning for `extensions` and for Prism
  extensions in `ast_matchers`, which the parser scanner cannot run.

**When Prism becomes the default (a later minor):**

- `[DEPRECATED]` warnings for `receiver_messages` and `AstMatchers::BaseMatcher` subclasses, including
  `MessageReceiversMatcher` subclasses, each naming the Prism replacement; and for the `prism:` value `false`/unset
  as an explicit opt-out of Prism, if there is one.
- Built-in `AstMatchers::RailsModelMatcher` and `DefaultI18nSubjectMatcher` names keep working without warning in
  the Rails mode, which handles both: they are in many configs. There is no Prism matcher for them; the Ruby mode
  warns and points to the Rails mode.
- The config template lists `PrismMatchers` only.

**Major (parser removed):**

- Remove `receiver_messages`, `AstMatchers::BaseMatcher`, `MessageReceiversMatcher`, `RubyAstCallFinder`, the parser
  code paths in `RubyScanner`/`ErbAstScanner`, and the `i18n-tasks-skip-prism` magic comment.
- `receiver_messages` and parser matchers become a configuration error naming the replacement.
- Prism extensions in `ast_matchers` stop running: `ast_matchers` only accepts the built-in names below.
- Accept the names `AstMatchers::RailsModelMatcher` and `DefaultI18nSubjectMatcher` in config, as no-ops in the
  Rails mode.

## Open questions

1. **`DefaultI18nSubjectMatcher` in Ruby mode / outside `*Mailer` classes.** Accept the narrower Prism behaviour, or
   make the Prism mailer rules detect mailers by superclass or path (`app/mailers/`)?
2. **Warning level.** Warnings are `[WARN]` once per process. Should they be `[DEPRECATED]` already, or silenceable?
3. **Nested calls of the Rails rules.** Should the arguments and block of calls the Rails rules handle be visited,
   e.g. `t(".body")` inside `mail(to: …) { … }`? That would find more keys in existing projects.
