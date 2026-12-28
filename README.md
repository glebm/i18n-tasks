# i18n-tasks [![Build Status][badge-ci]][ci] [![Gitter](https://badges.gitter.im/Join%20Chat.svg)](https://gitter.im/glebm/i18n-tasks?utm_source=badge&utm_medium=badge&utm_campaign=pr-badge&utm_content=badge)

[![Stand With Ukraine](https://raw.githubusercontent.com/vshymanskyy/StandWithUkraine/main/banner2-direct.svg)](https://stand-with-ukraine.pp.ua/)

i18n-tasks helps you find and manage missing and unused translations.

<img width="539" height="331" src="https://i.imgur.com/XZBd8l7.png">

This gem analyses code statically for key usages, such as `I18n.t('some.key')`, in order to:

- Report keys that are missing or unused.
- Pre-fill missing keys, optionally from Google Translate or DeepL (Pro or Free).
- Remove unused keys.

Thus addressing the two main problems of [i18n gem][i18n-gem] design:

- Missing keys only blow up at runtime.
- Keys no longer in use may accumulate and introduce overhead, without you knowing it.

## Table of Contents

- [Quick Start](#quick-start)
- [Commands](#commands)
  - [Check health](#check-health)
  - [Find usages](#find-usages)
  - [Add missing keys](#add-missing-keys)
  - [Translate missing keys](#translate-missing-keys)
  - [Remove unused keys](#remove-unused-keys)
  - [Prune keys not in base locale](#prune-keys-not-in-base-locale)
  - [Normalize](#normalize)
  - [Move / rename / merge keys](#move--rename--merge-keys)
  - [Copy keys](#copy-keys)
  - [Delete keys](#delete-keys)
  - [Compose tasks](#compose-tasks)
- [Configuration](#configuration)
  - [Locales](#locales)
  - [Storage & locale files](#storage--locale-files)
    - [Pattern router](#pattern-router)
    - [Conservative router](#conservative-router)
    - [Isolating router](#isolating-router)
    - [Key pattern syntax](#key-pattern-syntax)
    - [Custom adapters](#custom-adapters)
    - [Rails credentials](#rails-credentials)
  - [Usage search](#usage-search)
    - [Prism-based scanner](#prism-based-scanner)
  - [Fine-tuning](#fine-tuning)
    - [JavaScript and other files read by the regexp scanner](#javascript-and-other-files-read-by-the-regexp-scanner)
  - [Environment variables & dotenv](#environment-variables--dotenv)
- [Translation backends](#translation-backends)
  - [Google Translate](#google-translate)
  - [DeepL](#deepl)
  - [Yandex](#yandex)
  - [OpenAI](#openai)
  - [watsonx](#watsonx)
  - [Your own backend](#your-own-backend)
- [Features & limitations](#features--limitations)
  - [Relative keys](#relative-keys)
  - [Plural keys](#plural-keys)
  - [Reference keys](#reference-keys)
  - [Dynamic keys](#dynamic-keys)
  - [I18n.localize](#i18nlocalize)
  - [`t()` keyword arguments](#t-keyword-arguments)
  - [Unexpected normalization](#unexpected-normalization)
- [Advanced](#advanced)
  - [Interactive console](#interactive-console)
  - [CSV import / export](#csv-import--export)
  - [Add custom tasks](#add-custom-tasks)
- [Contributing](#contributing)

## Quick Start

i18n-tasks can be used with any project using the ruby [i18n gem][i18n-gem] (default in Rails). It requires Ruby 3.1 or later.

1. Add to your `Gemfile`:

   ```ruby
   gem 'i18n-tasks', '~> 1.3', group: :development
   ```

2. Copy the default [configuration file](#configuration):

   ```sh
   $ cp $(bundle exec i18n-tasks gem-path)/templates/config/i18n-tasks.yml config/
   ```

3. Run your first health check:

   ```sh
   $ bundle exec i18n-tasks health
   ```

That's it. See [Commands](#commands) for the full list of tasks, or [Configuration](#configuration) to tailor the setup to your project.

**Optional:** copy a test that checks for missing/unused translations on every CI run:

```sh
# RSpec
$ cp $(bundle exec i18n-tasks gem-path)/templates/rspec/i18n_spec.rb spec/

# Minitest
$ cp $(bundle exec i18n-tasks gem-path)/templates/minitest/i18n_test.rb test/
```

## Commands

Run `bundle exec i18n-tasks` to get the list of all the tasks with short descriptions.

### Check health

`bundle exec i18n-tasks health` checks if any keys are missing or not used,
that interpolation variables are consistent across locales,
and that all the locale files are normalized (auto-formatted):

```sh
$ bundle exec i18n-tasks health
```

Each check is also available on its own:

```sh
$ bundle exec i18n-tasks missing
$ bundle exec i18n-tasks unused
$ bundle exec i18n-tasks check-consistent-interpolations
$ bundle exec i18n-tasks check-reserved-interpolations
$ bundle exec i18n-tasks check-normalized
```

`bundle exec i18n-tasks eq-base` lists translations that are equal to the base locale's value, which are often untranslated.

### Find usages

See where the keys are used with `bundle exec i18n-tasks find`:

```sh
$ bundle exec i18n-tasks find common.help
$ bundle exec i18n-tasks find 'auth.*'
$ bundle exec i18n-tasks find '{number,currency}.format.*'
```

<img width="437" height="129" src="https://i.imgur.com/VxBrSfY.png">

### Add missing keys

Add missing keys with placeholders (base value or humanized key):

```sh
$ bundle exec i18n-tasks add-missing
```

This and other tasks accept arguments:

```sh
$ bundle exec i18n-tasks add-missing -v 'TRME %{value}' fr
```

Pass `--help` for more information:

```sh
$ bundle exec i18n-tasks add-missing --help
Usage: i18n-tasks add-missing [options] [locale ...]
    -l, --locales en,es,ru           Locale(s) to process. Special: base. Default: all
    -f, --format FORMAT              Output format: terminal-table, yaml, json, keys, inspect, key-values
    -p, --pattern PATTERN            Filter by key pattern (e.g. 'common.*')
    -v, --value VALUE                Value. Interpolates: %{value}, %{human_key}, %{key}, %{default}, %{value_or_human_key}, %{value_or_default_or_human_key}. Default: %{value_or_default_or_human_key}
        --nil-value                  Set value to nil. Takes precedence over the value argument.
        --verbose                    Verbose output
    -h, --help                       Show this message
```

### Translate missing keys

Translate missing keys using a backend service of your choice.

```sh
$ bundle exec i18n-tasks translate-missing

# accepts backend, from and locales options
$ bundle exec i18n-tasks translate-missing --from=base es fr --backend=google
```

Available backends:

- `google` – [Google Translate](#google-translate)
- `deepl` – [DeepL](#deepl)
- `yandex` – [Yandex](#yandex) (deprecated)
- `openai` – [OpenAI](#openai)
- `watsonx` – [watsonx](#watsonx)
- a class of your own – [Your own backend](#your-own-backend)

### Remove unused keys

```sh
$ bundle exec i18n-tasks unused
$ bundle exec i18n-tasks remove-unused
```

These tasks can infer [dynamic keys](#dynamic-keys) such as `t("category.\#{category.name}")` if you set
`search.strict` to false, or pass `--no-strict` on the command line.

If you want to keep the ordering from the original language file when using remove-unused, pass
`-k` or `--keep-order`.

### Prune keys not in base locale

Remove keys from non-base locales that are absent in the base locale:

```sh
$ bundle exec i18n-tasks prune
```

Pass `-k` or `--keep-order` to preserve the original key ordering in the locale files.

### Normalize

Sort the keys:

```sh
$ bundle exec i18n-tasks normalize
```

Sort the keys, and move them to the respective files as defined by [`config.write`](#storage--locale-files):

```sh
$ bundle exec i18n-tasks normalize -p
```

### Move / rename / merge keys

`bundle exec i18n-tasks mv <pattern> <target>` is a versatile task to move or delete keys matching the given pattern.

All nodes (leafs or subtrees) matching [`<pattern>`](#key-pattern-syntax) are merged together and moved to `<target>`.

Rename a node (leaf or subtree):

```sh
$ bundle exec i18n-tasks mv user account
```

Move a node:

```sh
$ bundle exec i18n-tasks mv user_alerts user.alerts
```

Move the children one level up:

```sh
$ bundle exec i18n-tasks mv 'alerts.{:}' '\1'
```

Merge-move multiple nodes:

```sh
$ bundle exec i18n-tasks mv '{user,profile}' account
```

Merge (non-leaf) nodes into parent:

```sh
$ bundle exec i18n-tasks mv '{pages}.{a,b}' '\1'
```

### Copy keys

`bundle exec i18n-tasks cp <pattern> <target>` works like `mv`, but keeps the original keys:

```sh
$ bundle exec i18n-tasks cp user account
```

### Delete keys

Delete the keys by using the `rm` task:

```sh
$ bundle exec i18n-tasks rm 'user.{old_profile,old_title}' another_key
```

### Compose tasks

`i18n-tasks` also provides composable tasks for reading, writing and manipulating locale data. Examples below.

`add-missing` implemented with `missing`, `tree-set-value` and `data-merge`:

```sh
$ bundle exec i18n-tasks missing -f yaml fr | bundle exec i18n-tasks tree-set-value 'TRME %{value}' | bundle exec i18n-tasks data-merge
```

`remove-unused` implemented with `unused` and `data-remove` (sans the confirmation):

```sh
$ bundle exec i18n-tasks unused -f yaml | bundle exec i18n-tasks data-remove
```

Remove all keys from `fr` that do not exist in `en`. Do not change `en`:

```sh
$ bundle exec i18n-tasks missing -t diff -f yaml en | bundle exec i18n-tasks tree-mv en fr | bundle exec i18n-tasks data-remove
```

See the full list of tasks with `bundle exec i18n-tasks --help`.

## Configuration

Configuration is read from `config/i18n-tasks.yml` or `config/i18n-tasks.yml.erb`.
Inspect the configuration with `bundle exec i18n-tasks config`.

Install the [default config file][config] with:

```sh
$ cp $(bundle exec i18n-tasks gem-path)/templates/config/i18n-tasks.yml config/
```

Settings are compatible with Rails by default.

### Locales

By default, `base_locale` is set to `en` and `locales` are inferred from the paths to data files.
You can override these in the [config][config].

### Storage & locale files

The default data adapter supports YAML and JSON files.

i18n-tasks can manage multiple translation files and read translations from other gems.
To find out more see the `data` options in the [config][config].
NB: By default, only `%{locale}.yml` files are read, not `namespace.%{locale}.yml`. Make sure to check the config.

A `data.read` path without `%{locale}`, such as `config/locales/all.yml`, may hold several locales in one file.
i18n-tasks compares each locale with its own keys only, and when it writes a locale to such a file, it keeps the other locales in it.

For writing to locale files i18n-tasks provides three routers.

#### Pattern router

Pattern router organizes keys based on a list of key patterns, as in the example below:

```yaml
data:
  router: pattern_router
  # a list of {key pattern => file} routes, matched top to bottom
  write:
    # write models.* and views.* keys to the respective files
    - ["{models,views}.*", 'config/locales/\1.%{locale}.yml']
    # or, write every top-level key namespace to its own file
    - ["{:}.*", 'config/locales/\1.%{locale}.yml']
    # default, sugar for ['*', path]
    - "config/locales/%{locale}.yml"
```

#### Conservative router

Conservative router keeps the keys where they are found, or infers the path from base locale.
If the key is completely new, conservative router will fall back to pattern router behaviour.
Conservative router is the **default** router.

```yaml
data:
  router: conservative_router
  write:
    - ["devise.*", "config/locales/devise.%{locale}.yml"]
    - "config/locales/%{locale}.yml"
```

If you want to have i18n-tasks reorganize your existing keys using `data.write`, either set the router to
`pattern_router` as above, or run `bundle exec i18n-tasks normalize -p` (forcing the use of the pattern router for that run).

#### Isolating router

Isolating router assumes each YAML file is independent and can contain similar keys.

As a result, the translations are written to an alternate target file for each source file
(only the `%{locale}` part is changed to match target locale). Thus, it is not necessary to
specify any `write` configuration (in fact, it would be completely ignored).

This can be useful for example when using [ViewComponent sidecars](https://viewcomponent.org/guide/translations.html)
(ViewComponent assigns an implicit scope to each sidecar YAML file but `i18n-tasks` is not aware of
that logic, resulting in collisions):

- `app/components/movies_component.en.yml`:

  ```yaml
  en:
    title: Movies
  ```

- `app/components/games_component.en.yml`
  ```yaml
  en:
    title: Games
  ```

This router has a limitation, though: it does not support detecting missing keys from code usage
(since it is not aware of the implicit scope logic).

#### Key pattern syntax

A special syntax similar to file glob patterns is used throughout i18n-tasks to match translation keys:

|   syntax   | description                                              |
| :--------: | :------------------------------------------------------- |
|    `*`     | matches everything                                       |
|    `:`     | matches a single key                                     |
|    `*:`    | matches part of a single key                             |
| `{a, b.c}` | match any in set, can use `:` and `*`, match is captured |

Example of usage:

```sh
$ bundle exec i18n-tasks mv "{:}.contents.{*}_body" "\1.attributes.\2.body"

car.contents.name_body ⮕ car.attributes.name.body
car.contents.description_body ⮕ car.attributes.description.body
truck.contents.name_body ⮕ truck.attributes.name.body
truck.contents.description_body ⮕ truck.attributes.description.body
```

#### Custom adapters

If you store data somewhere but in the filesystem, e.g. in the database or mongodb, you can implement a custom adapter.
See the [file system adapter][adapter-example] for an example.
If you have implemented a custom adapter please share it on [the wiki][wiki].

#### Rails credentials

If you use Rails credentials and want to load e.g. credentials for translation backends, convert your `i18n-tasks.yml` to `i18n-tasks.yml.erb` and add
a `require "./config/application"` line to load Rails.

```yaml
# config/i18n-tasks.yml.erb
<% require "./config/application" %>

# ...

translation:
  backend: google
  google_translate_api_key: <%= Rails.application.credentials.google_translate_api_key %>
```

### Usage search

i18n-tasks uses an AST scanner for `.rb` and `.erb` files, and a regexp scanner for all other files.
New scanners can be added easily: please refer to [this example](https://github.com/glebm/i18n-tasks/wiki/A-custom-scanner-example).

See the `search` section in the [config file][config] for all available configuration options.
NB: By default, only the `app/` directory is searched.

#### Prism-based scanner

There is a scanner based on [Prism](https://github.com/ruby/prism), usable in two different modes.
Setting `search.mode` to `"rails"` or `"ruby"` turns it on, as the [config template][config] does.

_Deprecated_: when `search.mode` is not set, a scanner based on whitequark/parser is used. i18n-tasks 2.0 will remove it, with `ast_matchers`, `receiver_messages`, `relative_roots` for Ruby and ERB files, and `i18n-tasks-skip-prism` comments. Follow [UPGRADING.md](UPGRADING.md) to switch: it compares the keys before and after. `search.prism`, the name of `search.mode` before 1.4.0, still works, but is deprecated too.

- `rails` mode parses Rails code and handles context such as controllers, before_actions, model translations and more.
- `ruby` mode parses Ruby code only, and works similar to the existing whitequark/parser-implementation.
- The parser is used for both ruby and ERB files.

##### `rails` mode

It handles the following cases:

- Translations called in `before_actions`
- Translations called in nested methods
- `Model.human_attribute_name` calls
- `Model.model_name.human` calls
- `activemodel` keys for these calls on Active Model classes, which include `ActiveModel::Model`, `ActiveModel::API` or
  `ActiveModel::Validations`, or extend `ActiveModel::Translation`, and `activerecord` keys for the rest. Single-table
  inheritance is followed for both.
- Symbol error messages in models: `validates :email, uniqueness: {message: :already_taken}`, `validates_*_of ..., message: :custom` and `errors.add(:base, :custom)`. Any key in Rails' lookup chain counts, from `activerecord.errors.models.<model>.attributes.<attribute>.<message>` to `errors.messages.<message>`. Rails' own messages such as `:blank` and `:taken` are skipped. Messages of Active Model classes (`activemodel.errors`), in concerns, in `with_options`, and for attributes given as a splat are not found: list them in `ignore_unused`.

Enable it by adding the following to your `config/i18n-tasks.yml`:

```yaml
search:
  mode: "rails"
```

##### `ruby` mode

It finds all `I18n.t`, `I18n.translate`, `t` and `translate` calls in Ruby code. Enable it by adding:

```yaml
search:
  mode: "ruby"
```

##### Prism extensions

The Prism scanner is extended with classes listed in `search.extensions`. Each one implements `match`, which finds the keys used by method calls, `scopes`, which says what relative keys are relative to, or both. For your own translation methods, subclass `TranslationMethod`, which finds `t` and `I18n.t`:

```ruby
# config/i18n_tasks/it_method.rb
class ItMethod < I18n::Tasks::Scanners::Extensions::TranslationMethod
  def messages = %i[it]          # method names
  def receivers = [nil, "It"]    # constant names, or nil for no receiver: it(".key") and It.it("key")
end
```

```yaml
# config/i18n-tasks.yml
<% require "./config/i18n_tasks/it_method" %>
search:
  mode: "rails"
  extensions:
    - ItMethod
```

Keep the file out of `lib/` and `app/`: new Rails apps load everything there in production (`lib/` through `config.autoload_lib`), where i18n-tasks is usually not installed, so the app would crash at boot. If your extensions are already in `lib/i18n_tasks/`, move them, or add `i18n_tasks` to `config.autoload_lib(ignore: ...)` in `config/application.rb`.

For other calls, subclass `I18n::Tasks::Scanners::Extensions::Extension` and implement `match(call, context)`, which gets the call (its name, receiver and arguments) and where it is: the file, class and method. Extensions from the config run before the Rails rules, so one can take over `human_attribute_name` for some models.

The Prism scanner does not read `ast_matchers` or `receiver_messages`, which are for the whitequark/parser scanner. The Rails mode handles what the built-in `RailsModelMatcher` and `DefaultI18nSubjectMatcher` do on its own.

The Prism scanner does not read `relative_roots` either. Relative keys (`t(".title")`) are resolved by extensions that implement `scopes`: in Rails mode, built-in ones for views (under the last `app/views/`, so engines work too), ViewComponent, controllers and mailers. For cells, or components in another folder, implement `scopes(context)` in an `Extension` subclass. One class can implement both `match` and `scopes`.

_Deprecated_: subclasses of `I18n::Tasks::Scanners::PrismExtensions`, the format of 1.3, still work. Their `match` gets a Prism node instead of a call. i18n-tasks 2.0 will remove them: see [how to port one](skills/i18n-tasks-prism-extension/references/prism-extensions.md#porting-from-prismextensions).

See [the Prism extensions reference](skills/i18n-tasks-prism-extension/references/prism-extensions.md). The agent skill [i18n-tasks-prism-extension](skills/i18n-tasks-prism-extension/SKILL.md) writes, ports and checks extensions. To install it in Claude Code from this repository's plugin marketplace:

```
/plugin marketplace add glebm/i18n-tasks
/plugin install i18n-tasks@i18n-tasks
```

The plugin follows the `main` branch, not the version of the gem. Claude Code doesn't update plugins from third-party marketplaces by default: run `/plugin marketplace update i18n-tasks` to get the latest, or turn on auto-update under `/plugin` → Marketplaces. Other agents can use the `skills/i18n-tasks-prism-extension` folder from this repository as it is.

##### Help us out with testing

Please install the latest version of the gem and run `bundle exec i18n-tasks check-prism` which will parse everything with the whitequark/parser-based scanner and then everything with the Prism-scanner and try to compare the results.

Open up issues with any parser crashes, missed translations or false positives.

### Fine-tuning

Add hints to static analysis with magic comment hints (lines starting with `(#|/) i18n-tasks-use` by default):

```ruby
# i18n-tasks-use t('activerecord.models.user') # let i18n-tasks know the key is used
User.model_name.human
```

You can also explicitly ignore keys appearing in locale files via `ignore*` settings.

If you have helper methods that generate translation keys, such as a `page_title` method that returns `t '.page_title'`,
or a `Spree.t(key)` method that returns `t "spree.#{key}"`, use the built-in `PatternMapper` to map these.

For more complex cases, you can implement a [custom scanner][custom-scanner-docs].

See the [config file][config] to find out more.

#### JavaScript and other files read by the regexp scanner

The regexp scanner finds `t(...)`, `translate(...)`, `I18n.t(...)` and `I18n.translate(...)` calls, and a `scope:`
keyword argument given first after the key. It does not read a `scope` in a JavaScript options object:
`I18n.t("name", { scope: "user" })` gives `name`. For such a call, mark the scoped key as used with an
`i18n-tasks-use` comment (see [Fine-tuning](#fine-tuning)), and add the bare key to `ignore_missing`:

```js
// i18n-tasks-use t("user.name")
I18n.t("name", { scope: "user" });
```

To also find calls on another receiver, such as `i18n.t(...)` with [i18n-js](https://github.com/fnando/i18n), give your
JavaScript files a scanner of their own with `translate_call`, a regexp of the call's name that replaces the default.
`search.scanners` replaces the default scanners, so list those too:

```yaml
search:
  scanners:
    - ["::I18n::Tasks::Scanners::RubyScanner", {only: ["*.rb"]}]
    - ["::I18n::Tasks::Scanners::ErbAstScanner", {only: ["*.erb"]}]
    - - "::I18n::Tasks::Scanners::PatternWithScopeScanner"
      - exclude: ["*.erb", "*.rb", "*.js", "*.jsx", "*.mjs", "*.cjs", "*.ts", "*.tsx", "*.vue"]
    # The default translate_call, plus calls on the receiver `i18n.` but not on names such as `my_i18n.`:
    - - "::I18n::Tasks::Scanners::PatternWithScopeScanner"
      - only: ["*.js", "*.jsx", "*.mjs", "*.cjs", "*.ts", "*.tsx", "*.vue"]
        translate_call: '(?<=^|[^\p{L}_''\-.]|I18n\.|\bi18n\.)t(?:!|ranslate!?)?'
```

If some of your JavaScript calls another library's `i18n.t`, such as i18next's, leave those files out with
`search.exclude`.

### Environment variables & dotenv

i18n-tasks supports loading environment variables from `.env` files using the [dotenv](https://github.com/bkeepers/dotenv) gem.
This is particularly useful for storing translation API keys and other sensitive configuration.

If you have `dotenv` in your Gemfile, i18n-tasks will automatically load environment variables from `.env` files
before executing commands. This means you can store your API keys in a `.env` file:

```sh
# .env
GOOGLE_TRANSLATE_API_KEY=your_google_api_key
DEEPL_AUTH_KEY=your_deepl_api_key
OPENAI_API_KEY=your_openai_api_key
```

The dotenv integration works seamlessly – no additional configuration is required. If `dotenv` is not available,
i18n-tasks will continue to work normally using system environment variables.

## Translation backends

### Google Translate

`i18n-tasks translate-missing` requires a Google Translate API key. Create one in the [Google Cloud console](https://console.cloud.google.com/apis/credentials):
enable the Cloud Translation API for your project, then go to APIs & Services -> Credentials -> Create Credentials -> API key,
and restrict the key to the Cloud Translation API.

Put the key in `GOOGLE_TRANSLATE_API_KEY` environment variable or in the config file.

```yaml
# config/i18n-tasks.yml
translation:
  backend: google
  google_translate_api_key: <Google Translate API key>
```

or via environment variable:

```sh
GOOGLE_TRANSLATE_API_KEY=<Google Translate API key>
```

### DeepL

`i18n-tasks translate-missing` requires a DeepL API key. DeepL offers both a Pro plan and a [Free plan](https://www.deepl.com/en/pro#api) (limited to 500,000 characters/month). Get your API key at [DeepL](https://www.deepl.com/en/pro#api). You can specify alias locales if you only use the simple locales internally.

```yaml
# config/i18n-tasks.yml
translation:
  backend: deepl
  deepl_api_key: <DeepL API key>
  deepl_host: <optional, see note below>
  deepl_version: <optional, deepl-rb 3.x only (deprecated)>
  deepl_glossary_ids:
    - uuid
  deepl_options:
    formality: prefer_less
  deepl_locale_aliases:
    en: en-us
    pt: pt-br
```

or via environment variables:

```bash
DEEPL_AUTH_KEY=<DeepL API key>
DEEPL_HOST=<optional, see note below>
DEEPL_VERSION=<optional, see note below>
```

`deepl-rb` 3.x is deprecated and will be removed in the next major release; upgrade to `deepl-rb` 4.x. `deepl_version` is deprecated and only used with `deepl-rb` 3.x; `deepl-rb` 4.x has no API version setting and warns when it is set.

> **Free API:** If you are using a DeepL Free account, set `deepl_host` to `https://api-free.deepl.com` (or set the `DEEPL_HOST` environment variable).
>
> ```yaml
> translation:
>   deepl_api_key: "your-free-api-key"
>   deepl_host: "https://api-free.deepl.com"
> ```

### Yandex

_Deprecated_: the Yandex backend will be removed in the next major release. Yandex stopped its free Translate API in 2020, and the `yandex-translator` gem it uses has had no release since. Use another backend.

`i18n-tasks translate-missing` requires a Yandex API key, get it at [Yandex](https://tech.yandex.com/translate).

```yaml
# config/i18n-tasks.yml
translation:
  backend: yandex
  yandex_api_key: <Yandex API key>
```

or via environment variable:

```sh
YANDEX_API_KEY=<Yandex API key>
```

### OpenAI

`i18n-tasks translate-missing` requires an OpenAI API key, get it at [OpenAI](https://openai.com/).

```yaml
# config/i18n-tasks.yml
translation:
  backend: openai
  openai_api_key: <OpenAI API key>
  openai_model: <optional>
  openai_reasoning_effort: <optional>
  openai_temperature: <optional>
```

or via environment variable:

```sh
OPENAI_API_KEY=<OpenAI API key>
OPENAI_MODEL=<optional>
```

The model defaults to `gpt-6-luna`, with `openai_reasoning_effort: none`. With any other `openai_model`, no reasoning effort is sent unless you set one.

The translator sends temperature as usual when `openai_reasoning_effort` is unset or `none`. With other reasoning efforts, it omits temperature; do not configure `openai_temperature` at the same time. Some newer models reason by default and reject the temperature unless `openai_reasoning_effort` is set.

Each text is sent with its key, such as `orders.status.open`, so that the model knows where the text is used. Interpolations such as `%{name}` are sent as they are. Instructions about both, and about the answer format, are added to your own `openai_system_prompt` or `openai_locale_prompts` too.

Each text is sent with its key, such as `orders.status.open`, so that the model knows where the text is used. Interpolations such as `%{name}` are sent as they are. Instructions about both, and about the answer format, are added to your own `openai_system_prompt` or `openai_locale_prompts` too.

### watsonx

`i18n-tasks translate-missing` requires a watsonx project and an API key, get it at [IBM watsonx](https://www.ibm.com/watsonx/).

```yaml
# config/i18n-tasks.yml
translation:
  backend: watsonx
  watsonx_api_key: <watsonx API key>
  watsonx_project_id: <watsonx project id>
  watsonx_model: <optional>
```

or via environment variable:

```sh
WATSONX_API_KEY=<watsonx API key>
WATSONX_PROJECT_ID=<watsonx project id>
WATSONX_MODEL=<optional>
```

### Your own backend

To translate with another service or tool, write a class with a `translate` method:

```ruby
# config/i18n_tasks/my_translator.rb
class MyTranslator
  # @param config [Hash] the `translation` section of config/i18n-tasks.yml
  def initialize(config)
    @client = MyService.new(config[:my_service_api_key])
  end

  # @return [Array<String>] the translations, in the order of `texts`
  def translate(texts, from:, to:, html:, keys:, **)
    texts.map { |text| @client.translate(text, from, to) }
  end
end
```

`initialize` is optional. Require the file at the top of the config, and set the class name as the backend:

```yaml
# config/i18n-tasks.yml
<% require "./config/i18n_tasks/my_translator" %>
translation:
  backend: MyTranslator
  my_service_api_key: <%= ENV["MY_SERVICE_API_KEY"] %>
```

`translate` is called once for each batch, and receives:

- `texts`: an Array of Strings. Interpolations are sent as they are, so the backend must keep `%{name}` unchanged. Run `i18n-tasks check-consistent-interpolations` afterwards to find any that changed, except in the texts of arrays, which it does not check.
- `from` and `to`: locales, such as `en` and `pt-BR`.
- `html`: `true` if the texts are HTML, i.e. their keys end in `_html` or `.html`, or are plural forms of such a key. Texts of the two kinds are not mixed in a batch.
- `keys`: the key of each text, without the locale, such as `orders.status.open`. The texts of an array share its key.
- `**`: keep it, as later versions may pass more.

A batch has at most 50 keys, and all texts of an array are in one batch, so `texts` can be longer. To change the number of keys, add a `batch_size` method. If `translate` raises an error, or does not return a String for each text, the batch is skipped with a warning and the others are still translated.

Keep the file out of `lib/` and `app/`: Rails loads everything there in production, where the gems it needs may not be installed. `i18n-tasks config` hides the values of settings that end in `api_key`, `auth_key`, `token`, `secret` or `password`, so name yours that way.

#### Example: a host with an OpenAI-compatible API

OrcaRouter, DeepSeek, Ollama and others speak OpenAI's API, so the `ruby-openai` gem can call them:

```ruby
# config/i18n_tasks/orca_router_translator.rb
require "json"
require "openai"

class OrcaRouterTranslator
  PROMPT = <<~TEXT
    Translate the text of each item from the locale %{from} to the locale %{to}. The key says where the text is used.
    Keep HTML tags and variables such as %%{name} unchanged.
    Return a JSON object with a "translations" array of strings: one per item, in the same order.
  TEXT

  def initialize(config)
    @model = config.fetch(:orcarouter_model)
    @client = OpenAI::Client.new(
      uri_base: "https://api.orcarouter.ai/v1",
      access_token: config.fetch(:orcarouter_api_key)
    )
  end

  def translate(texts, from:, to:, keys:, **)
    items = keys.zip(texts).map { |key, text| {key: key, text: text} }
    response = @client.chat(parameters: {
      model: @model,
      response_format: {type: "json_object"},
      messages: [
        {role: "system", content: format(PROMPT, from: from, to: to)},
        {role: "user", content: items.to_json}
      ]
    })
    JSON.parse(response.dig("choices", 0, "message", "content")).fetch("translations")
  end
end
```

```yaml
# config/i18n-tasks.yml
<% require "./config/i18n_tasks/orca_router_translator" %>
translation:
  backend: OrcaRouterTranslator
  orcarouter_api_key: <%= ENV["ORCAROUTER_API_KEY"] %>
  orcarouter_model: orcarouter/fusion
```

If the host rejects `response_format`, remove that line: not every host supports `json_object`.

## Features & limitations

`i18n-tasks` uses an AST scanner for `.rb` and `.erb` files, and a regexp-based scanner for other files, such as `.haml`.

### Relative keys

`i18n-tasks` offers support for relative keys, such as `t '.title'`.

✔ Keys relative to the file path they are used in (see [Usage search](#usage-search)) are supported.

✔ Keys relative to `controller.action_name` in Rails controllers are supported. The closest `def` name is used.

### Plural keys

✔ Plural keys, such as `key.{one,many,other,...}` are fully supported.

`missing` reports a plural group that lacks some of the locale's plural forms, e.g. `ru` needs `one`, `few`, `many`
and `other`. With the Prism scanner, a group that lacks plural forms in the base locale too, and that the source only
reads without `count:`, is not reported: it is a hash that happens to use plural names, such as
`sizes: {one: "Small", two: "Large"}` read as `t("sizes")` or `t("sizes.one")`. A group is still reported when any
call uses it, or may use it, with `count:`: e.g. `t("sizes", count: n)`, `t("sizes", **options)`,
`t("x", default: :sizes, count: n)`, `helpers.t("sizes", count: n)`, a dynamic key such as `t("#{kind}_sizes", count: n)`
(`--verbose` names it), a magic comment (`# i18n-tasks-use t("sizes")`), or a literal key in a file read by another
scanner, such as `= t("sizes")` in HAML. Calls that the scanners cannot read are not seen: a key with no static text
(`t(key, count: n)`, a helper that passes its argument on), a relative key in a helper, a dynamic `scope:`, or, in
HAML, Slim and other files without Prism, anything but a literal key, such as `default:` Symbols, Array keys,
`helpers.t` and interpolated keys. If such a call uses a group with
`count:`, add a magic comment for it, e.g. `# i18n-tasks-use t("sizes", count: 1)`.
To report every plural group, set `search.plural_usage: false`:

```yaml
search:
  mode: "rails"
  plural_usage: false
```

To stop reporting a single plural form in a locale, add it to `ignore_missing`, e.g. `other` in Polish:

```yaml
ignore_missing:
  pl:
    - "*.other"
```

Without `other`, `t` raises an error for decimals (`count: 1.5`), for counts passed as text (`count: "1,234"`), and, in
an app that does not load the rails-i18n plural rules, for most other counts. The pattern also hides an ordinary missing
key named `other`.

### Reference keys

✔ Reference keys (keys with `:symbol` values) are fully supported. These keys are copied as-is in
`add/translate-missing`, and can be looked up by reference or value in `find`.

### Dynamic keys

By default, dynamic keys such as `t "cats.#{cat}.name"` are not recognized.
I encourage you to mark these with [i18n-tasks-use hints](#fine-tuning).

Alternatively, you can enable dynamic key inference by setting `search.strict` to `false` in the config. In this case,
all the dynamic parts of the key will be considered used, e.g. `cats.tenderlove.name` would not be reported as unused.
Note that only one section of the key is treated as a wildcard for each string interpolation; i.e. in this example,
`cats.tenderlove.special.name` _will_ be reported as unused.

### I18n.localize

`I18n.localize` is not supported, use [i18n-tasks-use hints](#fine-tuning).
This is because the key generated by `I18n.localize` depends on the type of the object passed in and thus cannot be inferred statically.

### `t()` keyword arguments

✔ `scope` keyword argument is fully supported by the AST scanner, and also by the Regexp scanner but only when it is the first argument.

✔ `default` argument can be used to pre-fill locale files (AST scanner only).

### Unexpected normalization

`i18n-tasks` uses a YAML parser and emitter called `Psych` under the hood. `Psych` has its own heuristic on when
to use `|`, `>`, or `""` for multi-line strings. This can have some unexpected consequences, e.g. when normalizing:

```yaml
a: |
  Lorem ipsum dolor sit amet, consectetur
  Lorem ipsum dolor sit amet, consectetur
b: |
  Lorem ipsum dolor sit amet, consectetur
  Lorem ipsum dolor sit amet, consectetur
```

we get the result:

```yaml
a: |
  Lorem ipsum dolor sit amet, consectetur
  Lorem ipsum dolor sit amet, consectetur
b: "Lorem ipsum dolor sit amet, consectetur \nLorem ipsum dolor sit amet, consectetur\n"
```

The only difference between `a` and `b` is that `b` has an extra trailing space in each line.
This is an unfortunate side effect of `i18n-tasks` using `Psych`.

## Advanced

### Interactive console

`bundle exec i18n-tasks irb` starts an IRB session in i18n-tasks context. Type `guide` for more information.

### CSV import / export

See [i18n-tasks wiki: CSV import and export tasks](https://github.com/glebm/i18n-tasks/wiki/Custom-CSV-import-and-export-tasks).

### Add custom tasks

Tasks that come with the gem are defined in [lib/i18n/tasks/command/commands](lib/i18n/tasks/command/commands).
Custom tasks can be added easily, see the examples [on the wiki](https://github.com/glebm/i18n-tasks/wiki#custom-tasks).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to set up the project, run the tests, and write release notes.

[ci]: https://github.com/glebm/i18n-tasks/actions/workflows/tests.yml
[badge-ci]: https://github.com/glebm/i18n-tasks/actions/workflows/tests.yml/badge.svg
[config]: https://github.com/glebm/i18n-tasks/blob/main/templates/config/i18n-tasks.yml
[wiki]: https://github.com/glebm/i18n-tasks/wiki "i18n-tasks wiki"
[i18n-gem]: https://github.com/svenfuchs/i18n "svenfuchs/i18n on Github"
[adapter-example]: https://github.com/glebm/i18n-tasks/blob/main/lib/i18n/tasks/data/file_system_base.rb
[custom-scanner-docs]: https://github.com/glebm/i18n-tasks/wiki/A-custom-scanner-example
