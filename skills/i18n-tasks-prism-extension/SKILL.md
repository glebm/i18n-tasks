---
name: i18n-tasks-prism-extension
description: Write, port or debug an i18n-tasks Prism extension (its match or scopes method), so that i18n-tasks finds the translation keys used by a project's own helpers (e.g. `page_title(".title")`, `It.it("key")`, `I18nUtils.optional_t(key)`) or the relative keys of cells and components. Use when keys used through custom methods show up as unused or missing, or when porting `ast_matchers` or `receiver_messages` from the whitequark/parser scanner, which the Prism scanner does not read.
---

# Writing an i18n-tasks Prism extension

When `search.mode` is set to `"rails"` or `"ruby"`, i18n-tasks finds used keys by scanning Ruby with Prism.
It knows `t`, `I18n.t` and, in Rails mode, Rails helpers such as `human_attribute_name`. Calls to a project's own
helpers need an **extension**: a Ruby class listed in `search.extensions` that implements `match`. The reference is
[references/prism-extensions.md](references/prism-extensions.md), next to this file. It describes i18n-tasks `main`.
Check the project's version first (`bundle exec i18n-tasks --version`):

- 1.4.0 or later: follow this skill. If the project has extensions that subclass `PrismExtensions`, port them as
  "Porting from PrismExtensions" in the reference says.
- 1.3.x: there is no `Extensions` module yet. Upgrade, or follow
  [the skill of 1.3.0](https://github.com/glebm/i18n-tasks/blob/v1.3.0/skills/i18n-tasks-prism-extension/SKILL.md).
- 1.2.1 and earlier ignore `search.extensions` without a warning. Upgrade first.

## 1. Find the calls

Search the project for the helper and note every shape it is called with: receiver (none, a constant, something
else), the position of the key, keyword options such as `scope:`, and whether keys are relative (`".title"`).

```sh
grep -rnE "\b(page_title|optional_t)\b" app lib   # with and without parentheses: page_title ".title"
```

Also read the helper's definition, so `match` returns the keys it really looks up.

## 2. Pick the base class

- **The helper takes a key like `t` does** (first argument is the key, keywords are `t` options): subclass
  `I18n::Tasks::Scanners::Extensions::TranslationMethod` and set two methods. Nothing else is needed.

  ```ruby
  class OptionalTMethod < I18n::Tasks::Scanners::Extensions::TranslationMethod
    def messages = %i[optional_t]       # method names
    def receivers = ["I18nUtils"]       # constant names, or nil for a call without a receiver
  end
  ```

  A receiver name matches with or without a leading `::`. Calls without a receiver resolve relative keys; calls on
  a receiver do not. The built-in `TranslationMethod` for `t`/`I18n.t` always runs, so do not list `t` again.

- **Anything else** (the key is built from arguments, one call uses several keys, keys depend on a constant):
  subclass `I18n::Tasks::Scanners::Extensions::Extension` and implement `match`.

  ```ruby
  class PageTitleExtension < I18n::Tasks::Scanners::Extensions::Extension
    def messages = %i[page_title]

    # @param call [I18n::Tasks::Scanners::Extensions::Call] the name, receiver and arguments of the call
    # @param context [I18n::Tasks::Scanners::Extensions::Context] the file, class and method around the call
    def match(call, context)
      return unless call.receiver.nil?

      key = literal_string(call.arguments.first)   # String, Symbol or Integer literal, else nil
      translation(key, options: call.keywords.slice("scope")) if key
    end
  end
  ```

## 3. Rules for `match`

- Return `nil` (or `false`, e.g. from `condition && translation(key)`) when the call is not one you handle, so
  later extensions still see it.
- Return one `Match` or an Array of them, always built with `translation(key, options:, candidate_keys:)`.
  Anything else raises an `ArgumentError` that names the extension and stops the scan.
- `key` is a String or Symbol. A key starting with `.` is relative and is resolved like `t(".key")` where the call
  is (view, partial, controller action, mailer, or a `scopes` extension of the project). Do not resolve it yourself. If
  relative keys in some folder (e.g. `app/cells`) are not resolved at all, implement `scopes`
  instead of `match`: see "scopes" in the reference. One class can implement both `match` and `scopes`.
- `context` gives `file_path`, `class_name`, `superclass_name`, `method_name`, `private_method?`, and model lookups:
  `model_key(call.receiver)`, `model_ancestors(model_key)` and `model_includes(model_key)`. Use them to decide
  whether the call is yours, e.g. only for models that `include AttrJson::Model`. Do not keep `context`: it is
  reused for the next call.
- Pass `options: {"scope" => …}` to apply a scope; the key is dropped if the scope cannot be read statically.
- `candidate_keys` are other keys the call may fall back to, e.g. a generic `attributes.name`. Only for absolute
  keys: a relative key with candidate keys raises.
- `messages` returns Symbols or Strings, or `nil` to see every call (slower; avoid it).
- Read the call with `call.name`, `call.arguments` and `call.keywords` (literals as Ruby values, anything else as nil),
  and `literal_string(value)`. `call.receiver` is nil for a call without a receiver; otherwise it has `constant_name`
  (`"Foo::Bar"`, `"::Foo"` or nil), `self?` and `call`. `call.argument(0)` or `call.argument(:model)` gives the same for
  an argument, e.g. the class in `enum_label(User, :role)`, and its `value`: a Symbol, `true`, `false` or a Hash as Ruby
  has it. `call.unknown_arguments?` is true for `*args` and `**options`. `context.model_key(nil)` is the current class, so
  check that an argument is there before you pass it. Do not use `prism_node`: it is private and will change.
- Do not evaluate code. A value that is not a literal is `nil`: skip the call or return only the keys you
  can know.
- No state between calls, and no file or network access: `match` runs for every matching call in every file.

The scanner asks, for each call: the built-in `TranslationMethod`, then the extensions in `extensions` that implement `match` (first those whose
`messages` include the method name, then those with `messages` `nil`, each in the order listed), then (Rails mode)
the built-in Rails rules. So listing a catch-all extension first does not make it run before a named one, and
an extension for `human_attribute_name` replaces the Rails rule for the calls it claims; return `nil` for the rest. The
first that returns a match claims the call. The call's arguments are still scanned, so `page_title(t(".a"))` finds both keys.

## 4. Register it

Put the class in the project, e.g. `config/i18n_tasks/page_title_extension.rb`, and load it from the config, which is
ERB:

```yaml
# config/i18n-tasks.yml
<% require "./config/i18n_tasks/page_title_extension" %>
search:
  mode: "rails"
  extensions:
    - PageTitleExtension
```

Do not put it in `lib/` or `app/`. Rails eager loads `app/`, and `lib/` with `config.autoload_lib` (the default in new
apps), in production, where i18n-tasks is usually not installed: the app would crash at boot. If the project already
has extensions in `lib/i18n_tasks/`, move them and update the `require`, or add `i18n_tasks` to
`config.autoload_lib(ignore: ...)` in `config/application.rb`.

The Prism scanner does not read `ast_matchers` or `receiver_messages`, and only warns that they are deprecated. Port parser matchers (`AstMatchers::BaseMatcher`, `MessageReceiversMatcher`) and `receiver_messages` to the
classes above, list those in `extensions`, and remove the old entries once `search.mode` is set. Remove `AstMatchers::RailsModelMatcher` and `DefaultI18nSubjectMatcher` then too: the Rails mode
handles both. With `mode: "ruby"`, both are ignored: use `mode: "rails"` for Rails code.

## 5. Check it

1. Run `bundle exec i18n-tasks find <key>` for a key used only through the helper: it must list the call.
2. Run `bundle exec i18n-tasks unused` and `missing` before and after adding the extension. Keys used through the
   helper should leave `unused`, and no unrelated keys should change. Explain every difference.
3. Check that `ast_matchers` and `receiver_messages` hold nothing that the new extensions do not replace: the Prism
   scanner ignores them, and i18n-tasks 2.0 removes them.
4. If the project has specs for its tooling, add one that scans a small file:

   ```ruby
   Dir.mktmpdir do |dir|
     Dir.chdir(dir) do
       FileUtils.mkdir_p("app/controllers")
       File.write("app/controllers/events_controller.rb", <<~SOURCE)
         class EventsController < ApplicationController
           def show = page_title(".title")
         end
       SOURCE
       scanner = I18n::Tasks::Scanners::RubyScanner.new(
         config: {mode: "rails", paths: %w[app], extensions: %w[PageTitleExtension]}
       )
       expect(scanner.keys.map(&:key)).to eq(%w[events.show.title])
     end
   end
   ```
