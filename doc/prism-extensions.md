# Extending the Prism scanner

The Prism scanner is extended with classes listed in `search.extensions` (or added from code with
`I18n::Tasks.add_extension`). Each one subclasses `I18n::Tasks::Scanners::PrismMatchers::Extension` and is:

- a **matcher**, if it implements `match`: it gets a `Prism::CallNode` and a context (the file, class and method
  around the call) and returns the keys the call uses. Translation calls (`t`, `I18n.t`, …) are found by a built-in
  matcher, `TranslateMatcher`, and a project's own translation methods are subclasses of it;
- a **key scope**, if it implements `scopes`: it says what a relative key (`t(".title")`) is relative to in a file,
  class or method. The Rails mode's rules for views, ViewComponent, controllers and mailers are built-in key scopes.
  Key scopes replace `search.relative_roots`, which the Prism scanner does not read;
- or both, e.g. for cells: a matcher for a cell helper and a key scope for the cell's relative keys.

The Prism scanner does not read `search.ast_matchers` or `search.receiver_messages`, which are for the
whitequark/parser scanner.

[skills/i18n-tasks-prism-matcher/SKILL.md](../skills/i18n-tasks-prism-matcher/SKILL.md) is an agent skill for
writing, registering and checking a matcher.

## Built-in matchers

| Matcher                     | `prism: "rails"`                                                  | `prism: "ruby"`                                  |
|-----------------------------|-------------------------------------------------------------------|--------------------------------------------------|
| `PrismMatchers::TranslateMatcher` | Always runs: `t`, `t!`, `translate`, `translate!` without a receiver or on `I18n` | Same |
| `AstMatchers::RailsModelMatcher` | No-op: the visitor handles `human_attribute_name` and `model_name.human`, including `self.class`, calls inside the model and STI. A matcher can replace it for some models, see [ActiveModel attributes](#activemodel-attributes-attrjson) | Ignored, with the `ast_matchers` warning: model translations need the Rails mode |
| `AstMatchers::DefaultI18nSubjectMatcher` | No-op: the visitor handles `default_i18n_subject` (and `mail` without `subject:`) in `*Mailer` classes | Ignored, with the `ast_matchers` warning: relative keys in mailers need the Rails mode |

The Prism scanner does not read `ast_matchers`. When it lists anything other than these two in the Rails mode, one
warning names the ignored entries and points to `extensions`. Port a parser matcher to a subclass of
`TranslateMatcher` (for `MessageReceiversMatcher` subclasses) or `Extension`.

Differences from the parser scanner, kept as they are:

- The parser `DefaultI18nSubjectMatcher` resolves `.subject` from the file path anywhere (e.g. in a module included in
  mailers); Prism only in classes named `*Mailer`.

## Translation calls

`PrismMatchers::TranslateMatcher` finds `t`, `t!`, `translate` and `translate!` without a receiver, or on `I18n` or
`::I18n`. For a project's own translation methods, subclass it and set `messages` and `receivers`:

```ruby
# `I18nUtils.optional_t(key)`, e.g. ported from a parser-scanner MessageReceiversMatcher subclass:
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
warning pointing to `TranslateMatcher` when it is set.

## Matchers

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

## Matchers and key scopes in one class

Matchers and key scopes are both subclasses of `PrismMatchers::Extension`, which has the helpers of both. To write a
matcher and a key scope in one class, implement `match` (with `messages`) and `scopes`. The scanner makes one
instance per class and uses it as a matcher if the class implements `match`, and as a key scope if it implements
`scopes`. A class in `extensions` that is not an `Extension`, or implements neither,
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
