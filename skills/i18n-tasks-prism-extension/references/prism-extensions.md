# Extending the Prism scanner

This describes i18n-tasks 1.4 and later. For 1.3, which has no `Extensions` module, see
[the reference of 1.3.0](https://github.com/glebm/i18n-tasks/blob/v1.3.0/skills/i18n-tasks-prism-extension/references/prism-extensions.md).

The Prism scanner is extended with classes listed in `search.extensions` (or added from code with
`I18n::Tasks.add_extension`). Each one subclasses `I18n::Tasks::Scanners::Extensions::Extension` and
implements:

- `match`: it gets a call (its name, receiver and arguments) and a context (the file, class and method
  around the call) and returns the keys the call uses. Translation calls (`t`, `I18n.t`, …) are found by a built-in
  extension, `TranslationMethod`, and a project's own translation methods are subclasses of it;
- `scopes`: it says what a relative key (`t(".title")`) is relative to in a file,
  class or method. The Rails mode's rules for views, ViewComponent, controllers and mailers are built-in extensions
  that implement it. `scopes` replaces `search.relative_roots`, which the Prism scanner does not read;
- or both, e.g. for cells: `match` for a cell helper and `scopes` for the cell's relative keys.

The Prism scanner does not read `search.ast_matchers` or `search.receiver_messages`, which are for the
whitequark/parser scanner. Both are deprecated, and i18n-tasks 2.0 removes them with that scanner.

The agent skill in [SKILL.md](../SKILL.md) uses this reference for
writing, registering and checking an extension.

## Built-in extensions and parser matchers

| Class                       | `mode: "rails"`                                                  | `mode: "ruby"`                                  |
|-----------------------------|-------------------------------------------------------------------|--------------------------------------------------|
| `Extensions::TranslationMethod` | Always runs: `t`, `t!`, `translate`, `translate!` without a receiver or on `I18n` | Same |
| `AstMatchers::RailsModelMatcher` | No-op: the visitor handles `human_attribute_name` and `model_name.human`, including `self.class`, calls inside the model and STI. An extension can replace it for some models, see [ActiveModel attributes](#activemodel-attributes-attrjson) | Ignored: model translations need the Rails mode |
| `AstMatchers::DefaultI18nSubjectMatcher` | No-op: the visitor handles `default_i18n_subject` (and `mail` without `subject:`) in mailers | Ignored: relative keys in mailers need the Rails mode |

The Prism scanner does not read `ast_matchers`, and warns that it is deprecated. Port a parser matcher to a subclass
of `TranslationMethod` (for `MessageReceiversMatcher` subclasses) or `Extension`.

Differences from the parser scanner, kept as they are:

- The parser `DefaultI18nSubjectMatcher` resolves `.subject` from the file path anywhere (e.g. in a module included in
  mailers); Prism only in mailers: classes named `*Mailer`, with such a superclass, or in `app/mailers/`.

## Translation calls

`Extensions::TranslationMethod` finds `t`, `t!`, `translate` and `translate!` without a receiver, or on `I18n` or
`::I18n`. For a project's own translation methods, subclass it and set `messages` and `receivers`:

```ruby
# `I18nUtils.optional_t(key)`, e.g. ported from a parser-scanner MessageReceiversMatcher subclass:
class OptionalTMethod < I18n::Tasks::Scanners::Extensions::TranslationMethod
  def messages = %i[optional_t]
  def receivers = ["I18nUtils"]
end
```

```yaml
search:
  mode: "rails"
  extensions:
    - OptionalTMethod
```

- `receivers` are constant names, or `nil` for a call without a receiver. A name matches with or without a leading
  `::`: `"I18n"` matches `I18n.t` and `::I18n.t`.
- The first argument is the key and the keyword arguments are the options, as for `t`. Calls without a receiver
  resolve relative keys (`it(".title")`); calls on a receiver do not (`I18n.t(".title")` is the key `title`).
- The built-in `TranslationMethod` always runs, so a subclass adds calls; it does not replace `t`.
- Magic comments (`# i18n-tasks-use it("key")`) use the same extensions.
- A call with a configured name but another receiver, e.g. `Service.translate(...)`, is not a translation call, and
  translation calls in its arguments are found.

`search.receiver_messages` is deprecated with the parser scanner. The Prism scanner does not read it: subclass
`TranslationMethod` instead.

## match

```ruby
class PageTitleExtension < I18n::Tasks::Scanners::Extensions::Extension
  # The method names to look at; nil (the default) for every call.
  def messages
    %i[page_title]
  end

  # @param call [I18n::Tasks::Scanners::Extensions::Call]
  # @param context [I18n::Tasks::Scanners::Extensions::Context]
  # @return [nil, Match, Array<Match>]
  def match(call, context)
    return unless call.receiver.nil?

    key = literal_string(call.arguments.first)   # String/Symbol/Integer literal or nil
    translation(key, options: call.keywords.slice("scope")) if key
  end
end
```

```yaml
search:
  mode: "rails"
  extensions:
    - PageTitleExtension
```

- `Extension.new(scanner:)`, as for parser matchers; `scanner.config` gives the search config (e.g. `strict`).
- `messages` returns method names as Symbols or Strings, or `nil` for every call. It is read once, when the scanner
  is set up; anything else raises an `ArgumentError` naming the extension.
- `match(call, context)` receives a [`Call`](#the-call) and a `Context`, and returns `nil` (or `false`), one `Match`,
  or an Array of them. Anything else raises an `ArgumentError` naming the extension, so a mistake fails the scan
  instead of losing keys silently.
- The `Context` (`Extensions::Context`) tells where the call is: `file_path`, `template?` (not a `.rb` file),
  `rails?`, `class_name` (e.g. `"Admin::UsersController"`, with the modules around it), `class_path`
  (`["admin", "users_controller"]`), `superclass_name` (as written), `method_name` and `private_method?`. For model
  rules it resolves models as the Rails rules do: `model_key(call.receiver)` (`"admin/user"` for `User` inside
  `module Admin`, or the current class for `nil` and `self`), `model_ancestors(model_key)` (superclasses in the
  scanned files, for STI) and `model_includes(model_key)` (the modules the model and its superclasses `include`).
  The scanner reuses one context for every call, so read what you need and do not keep it.
- Helpers: `literal_string(value)`, and `translation(key, options: {}, candidate_keys: [])`, which builds a `Match`.
- `translation` takes a String or Symbol key, and raises for anything else, and for candidate keys of a relative
  key (which the visitor could not resolve).
- The visitor turns each `Match` into the same `TranslationCall` a `t` call produces at that node, so:
  - a key starting with `.` is relative and resolved like `t(".key")` at the same place, by the
    extensions that implement [`scopes`](#scopes): views, partials, view components, controller actions (and the
    controller), mailers, actions using a `before_action` method, and the project's own;
  - the `"scope"` option is applied, and the key is dropped if the scope cannot be read;
  - `candidate_keys` are reported like those of `human_attribute_name`.
- `match` also runs on the code in `i18n-tasks-use` magic comments.

### The call

| Method | Returns |
| --- | --- |
| `call.name` | The method name, e.g. `:page_title` |
| `call.receiver` | What the method is called on, or nil for a call without a receiver |
| `call.arguments` | The positional arguments, read like those of `t` calls: literals as Ruby values (Symbols as Strings), and anything else as nil, in its place |
| `call.keywords` | The keyword arguments, with String names and values read like `arguments`. Names that cannot be read, e.g. from `**options`, are left out |
| `call.argument(0)`, `call.argument(:model)` | One positional or keyword argument as an `Expression`, for what `arguments` and `keywords` do not tell, or nil if the call does not have it |

`call.arguments(strict: false)` and `call.keywords(strict: false)` read an interpolated String or Symbol as its source,
e.g. `"a.#{x}"`.

`call.unknown_arguments?` tells whether the call may pass more than these show: `*args`, `**options`, `...` or a keyword
with a computed name.

`receiver` and `argument` return an `Expression`:

| Method | Returns |
| --- | --- |
| `constant_name` | The name of a constant as written, e.g. `"Foo::Bar"` or `"::I18n"`, or nil for anything else |
| `value` | The literal as Ruby has it: a Symbol stays a Symbol, so `title(:saved)` can be told from `title("Saved!")`, and `true`, `false`, Floats and Hashes are read too. nil for anything else |
| `self?` | Whether it is `self` |
| `call` | The `Call`, if it is a method call, e.g. `User.model_name` as the receiver in `User.model_name.human`. Otherwise nil |

`context.model_key` takes an `Expression`: `context.model_key(call.argument(0))` is the model in
`enum_label(User, :role)`. It takes nil for the current class, so check first that the call has the argument.

If your extension needs something that a call does not give, open an issue. `prism_node` is private: it can change or go
away in any release.

### Order

For each method call, the Prism scanner asks, in this order:

1. The built-in `TranslationMethod`.
2. The extensions in `extensions` that implement `match`: first those whose `messages` include the method name, then those with `messages`
   `nil`, each in the order listed.
3. In Rails mode, the built-in Rails rules (`before_action`, `human_attribute_name`, `model_name.human`, `mail`,
   `default_i18n_subject`).

The first that matches claims the call, and later ones are not asked. This prevents duplicate occurrences, and lets
an extension replace a Rails rule for the calls it claims, e.g. `human_attribute_name` of AttrJson models.
`match` returning `nil` leaves the call to the Rails rules. The arguments and block of a call claimed by an extension are
still visited, so `page_title(t(".a"))` finds both keys, and in a controller an action that calls a method of the
controller still gets that method's keys. Calls the built-in Rails rules handle are an exception: their arguments
and block are not visited (except for `before_action`).

### ActiveModel attributes (AttrJson)

The Rails rules use `activemodel` keys for a class that includes `ActiveModel::Model`, `ActiveModel::API` or
`ActiveModel::Validations`, or extends `ActiveModel::Translation`, and for its subclasses. The module must be named in
the class or a superclass: other modules are not followed, so an AttrJson model (`include AttrJson::Model`) still gets
`activerecord.attributes`
([#738](https://github.com/glebm/i18n-tasks/issues/738)). An extension claims those calls and leaves the others to the
Rails rule:

```ruby
class AttrJsonExtension < I18n::Tasks::Scanners::Extensions::Extension
  def messages = %i[human_attribute_name]

  def match(call, context)
    model = context.model_key(call.receiver)
    return unless model && context.model_includes(model).include?("AttrJson::Model")

    attribute = literal_string(call.arguments.first)
    return unless attribute

    keys = [model, *context.model_ancestors(model)].map { |key| "activemodel.attributes.#{key}.#{attribute}" }
    translation(keys.first, candidate_keys: [*keys.drop(1), "attributes.#{attribute}"])
  end
end
```

`AttrJsonModels::Foo::Bar.human_attribute_name(:attribute)` then uses
`activemodel.attributes.attr_json_models/foo/bar.attribute`, and `User.human_attribute_name(:name)` still uses
`activerecord.attributes.user.name`.

## scopes

`scopes` says what a relative key is relative to. It gets the same `Context` as `match`, for the place where
the key is used, and returns the scopes, most specific first, each a list of key parts; or `nil` when it does not
apply, to let the next extension decide. An empty list means the key is not used.

```ruby
# Cells (cells-rails): Decidim::HeroCell and its templates in app/cells/decidim/hero/ resolve ".title" to
# "decidim.hero.title", as Cell::Translation does.
class CellScopes < I18n::Tasks::Scanners::Extensions::Extension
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
  mode: "rails"
  extensions:
    - CellScopes
```

- The same `Extension` base class, implementing `scopes` instead of, or as well as, `match`.
- Helpers: `template_path(file_path, root)` (the folders and the file name without extensions or the `_` of a
  partial, under `root`) and `class_path(context, suffix:)` (the class path without a suffix such as `"_cell"`).
- The extensions in `search.extensions` that implement `scopes` are asked first, in the order listed. With `mode: "rails"`, the built-in
  ones follow, in `Extensions::RailsExtensions`: `Views` (files under the last `app/views/`, outside classes),
  `ViewComponent` (classes under `app/components/` and their templates, including sidecar templates), `Controller`
  (`*Controller` classes: the action, then the controller, as Rails looks them up) and `Mailer` (`*Mailer`
  classes, classes with such a superclass, and those in `app/mailers/`). With `mode: "ruby"`, only the configured ones are used.
- For ViewComponent in another folder, subclass `RailsExtensions::ViewComponent` and override `root`:

  ```ruby
  class FrontendComponentScopes < I18n::Tasks::Scanners::Extensions::RailsExtensions::ViewComponent
    def root = %r{\A(?:.*/)?app/frontend/components/}
  end
  ```

- Relative keys in private methods of controllers and mailers are not resolved by the built-in extensions: the
  actions that call those methods get their keys. In components they are, as ViewComponent resolves them in any
  method. An extension of your own decides for itself.
- `context.class_path` follows `context.class_name`, so compact names count in full: `module Decidim::Conferences;
  class SpeakerCell` gives `["decidim", "conferences", "speaker_cell"]`. Acronyms follow the file's name: `OAuthController`
  in `oauth_controller.rb` gives `["oauth_controller"]`.
- A result that is not `nil` or a list of key part lists raises an `ArgumentError`.

## match and scopes in one class

`Extensions::Extension` has the helpers of both methods. To handle calls and relative keys in one class,
implement `match` (with `messages`) and `scopes`. The scanner makes one instance per class and asks it for calls if
the class implements `match`, and for relative keys if it implements `scopes`. A class in `extensions` that is not an `Extension`, or implements neither,
raises an `ArgumentError`.

```ruby
# Cells: `cell_title(".title")` in a cell, and the relative keys of cells.
class CellExtension < I18n::Tasks::Scanners::Extensions::Extension
  ROOT = %r{\A(?:.*/)?app/cells/}

  def messages = %i[cell_title]

  def match(call, _context)
    key = literal_string(call.arguments.first)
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

## Porting from PrismExtensions

i18n-tasks 1.3 had these classes in `I18n::Tasks::Scanners::PrismExtensions`, and `match` got a `Prism::CallNode`. Such
extensions still work in 1.4, next to new ones, and print a deprecation warning. i18n-tasks 2.0 will remove them.

1. Change `PrismExtensions` to `Extensions` in the superclass. An extension without its own `match`, i.e. one with only
   `scopes`, or a `TranslationMethod` with only `messages` and `receivers`, is done.
2. In `match`, rename `node` to `call`, and replace what reads the node:

   | `PrismExtensions` | `Extensions` |
   | --- | --- |
   | `args, keywords = arguments(node)` | `call.arguments` and `call.keywords` |
   | `arguments(node, strict: false)` | `call.arguments(strict: false)` and `call.keywords(strict: false)` |
   | `constant_name(node.receiver)` | `call.receiver&.constant_name` |
   | `node.name`, `node.receiver.nil?` | `call.name`, `call.receiver.nil?` |
   | `node.receiver.is_a?(Prism::SelfNode)` | `call.receiver&.self?` |
   | `node.receiver.name`, when the receiver is a call | `call.receiver&.call&.name` |
   | `context.model_key(node.receiver)` | `context.model_key(call.receiver)` |
   | `node.arguments.arguments[0]` | `call.argument(0)`. It is nil when the call has only keywords |
   | `context.model_key(node.arguments.arguments[0])` | `call.argument(0) && context.model_key(call.argument(0))`, as `model_key(nil)` is the current class |
   | `node.arguments.arguments.size` | `call.arguments.size`, which does not count the keywords. The node counts them as one argument |
   | `argument.is_a?(Prism::SymbolNode)`, `Prism::TrueNode` or `Prism::HashNode` | `call.argument(0)&.value` is a Symbol, `true` or a Hash |
   | `Prism::AssocSplatNode` or `Prism::SplatNode` among the arguments | `call.unknown_arguments?` |

   Replace every `is_a?(Prism::…)` check: a call and an `Expression` are not Prism nodes, so it would be false without an
   error, and the extension would stop finding keys.
3. Compare `bundle exec i18n-tasks unused` and `missing` before and after. They must not change.

An extension that must also run on 1.3 stays on `PrismExtensions` until the project no longer needs 1.3.
