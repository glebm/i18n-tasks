# frozen_string_literal: true

require "spec_helper"

RSpec.describe "MissingKeys" do
  describe "#required_plural_keys_for_locale(locale)" do
    let(:task) { I18n::Tasks::BaseTask.new }

    def configuration_from(locale)
      {
        "#{locale}": {
          i18n: {
            plural: {
              keys: %i[one other],
              rule: -> {}
            }
          }
        }
      }
    end

    context "when country code is lowercase" do
      let(:locale) { "en-gb" }
      let(:configuration) { configuration_from(locale) }

      before do
        allow(task).to receive(:load_rails_i18n_pluralization!).with(locale).and_return(configuration)
      end

      it "accesses the capitalized country code key and returns a populated set" do
        expect(task.required_plural_keys_for_locale(locale)).not_to be_empty
      end
    end

    context "when country code is uppercase" do
      let(:locale) { "en-GB" }
      let(:configuration) { configuration_from(locale) }

      before do
        allow(task).to receive(:load_rails_i18n_pluralization!).with(locale.downcase).and_return(configuration)
      end

      it "accesses the capitalized country code key and returns a populated set" do
        expect(task.required_plural_keys_for_locale(locale.downcase)).not_to be_empty
      end
    end

    context "when country code consists of three letters" do
      let(:locale) { "zh-YUE" }
      let(:configuration) { configuration_from(locale) }

      before do
        allow(task).to receive(:load_rails_i18n_pluralization!).with(locale.downcase).and_return(configuration)
      end

      it "accesses the country code key and returns a populated set" do
        expect(task.required_plural_keys_for_locale(locale.downcase)).not_to be_empty
      end
    end

    context "when locale is not present in configuration hash" do
      let(:locale) { "zz-zz" }
      let(:configuration) { configuration_from("en-us") }

      before do
        allow(task).to receive(:load_rails_i18n_pluralization!).with(locale).and_return(configuration)
      end

      it "returns an empty set" do
        expect(task.required_plural_keys_for_locale(locale)).to be_empty
      end
    end
  end

  describe "candidate keys in occurrences" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
      # 'en' contains 'events.success' but not 'events.create.success'
      "config/locales/en.yml" => {"en" => {"events" => {"success" => "Saved"}}}.to_yaml
    )

    it "does not report a usage missing if any candidate key exists in locale" do
      i18n = I18n::Tasks::BaseTask.new

      # Create an occurrence and attach candidate keys like the Prism scanner would
      occ = make_occurrence(path: "app/controllers/events_controller.rb", line: "t('.success')", line_num: 10, raw_key: ".success")
      occ.instance_variable_set(:@candidate_keys, ["events.create.success", "events.success"])

      key_occ = ::I18n::Tasks::Scanners::Results::KeyOccurrences.new(key: "events.create.success", occurrences: [occ])

      # Stub the scanner to return our key occurrence
      allow(i18n).to receive_messages(scanner: double(keys: [key_occ])) # rubocop:disable RSpec/VerifiedDoubles

      missing = i18n.missing_used_locale_forest(%w[en]).to_siblings

      expect(missing.leaves.to_a).to be_empty
    end

    it "finds a scanned key ending in a blank segment under the key without it, as I18n does" do
      i18n = I18n::Tasks::BaseTask.new
      occ = make_occurrence(path: "app/views/events/show.html.erb", line: "t('events.success..')", line_num: 1)
      key_occ = ::I18n::Tasks::Scanners::Results::KeyOccurrences.new(key: "events.success..", occurrences: [occ])
      allow(i18n).to receive_messages(scanner: double(keys: [key_occ])) # rubocop:disable RSpec/VerifiedDoubles

      expect(i18n.missing_used_locale_forest(%w[en])).to be_empty
    end

    it "reports a usage missing if no candidate key exists in locale" do
      i18n = I18n::Tasks::BaseTask.new
      occ = make_occurrence(path: "app/controllers/events_controller.rb", line: "t('.failure')", line_num: 10, raw_key: ".failure")
      occ.instance_variable_set(:@candidate_keys, ["events.create.failure", "events.failure"])
      key_occ = ::I18n::Tasks::Scanners::Results::KeyOccurrences.new(key: "events.create.failure", occurrences: [occ])
      allow(i18n).to receive_messages(scanner: double(keys: [key_occ])) # rubocop:disable RSpec/VerifiedDoubles

      missing = i18n.missing_used_locale_forest(%w[en]).to_siblings

      expect(missing.key_names(root: true)).to eq(["en.events.create.failure"])
    end
  end

  describe "a usage that several keys can satisfy, with one of them in the base locale" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en fr],
        search: {paths: %w[app/], mode: "rails"}
      }.to_yaml,
      "app/models/user.rb" => <<~RUBY,
        class User < ApplicationRecord
          def self.labels
            [human_attribute_name(:nick), human_attribute_name(:nowhere), User.model_name.human(count: 2)]
          end
        end
      RUBY
      "config/locales/en.yml" => {
        "en" => {"attributes" => {"nick" => "Nickname"}, "activerecord" => {"models" => {"user" => {"other" => "Users"}}}}
      }.to_yaml,
      "config/locales/fr.yml" => {"fr" => {"x" => "x"}}.to_yaml
    )

    it "is reported once in the other locales, under the key of the base locale" do
      expect(task.missing_locale_forest(locales: %w[fr], types: %i[used diff]).to_siblings.key_names).to contain_exactly(
        "attributes.nick", "activerecord.attributes.user.nowhere", "activerecord.models.user.other"
      )
    end

    it "is reported under the key of the base locale with only the used type" do
      forest = task.missing_locale_forest(types: %i[used]).to_siblings
      expect(forest.key_names(root: true)).to contain_exactly(
        "en.activerecord.attributes.user.nowhere",
        "fr.activerecord.attributes.user.nowhere", "fr.activerecord.models.user.other", "fr.attributes.nick"
      )
      expect(forest.get("fr.attributes.nick").data[:occurrences].map(&:path)).to eq ["app/models/user.rb"]
    end

    it "is not added by add-missing under a key that hides the one of the base locale" do
      TestCodebase.run_cmd("add-missing", "fr")
      fr = YAML.load_file("config/locales/fr.yml")["fr"]
      expect(fr["attributes"]).to eq("nick" => "Nickname")
      expect(fr["activerecord"]["attributes"]["user"].keys).to eq ["nowhere"]
    end
  end

  describe "Nested ActiveRecord model with Prism scanner (rails)" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en],
        search: {paths: %w[app/], mode: "rails"}
      }.to_yaml,
      "app/models/foo/bar.rb" => <<~RUBY,
        module Foo
          class Bar < ApplicationRecord
            attr_accessor :name
          end
        end

        Foo::Bar.human_attribute_name(:name)
      RUBY
      "config/locales/en.yml" => {
        "en" => {
          "activerecord" => {
            "attributes" => {"foo/bar" => {"name" => "Name"}}
          }
        }
      }.to_yaml
    )

    # The scanner should resolve Foo::Bar to the key "foo/bar" (Rails convention:
    # Model.model_name.i18n_key uses "/" as namespace separator). If it only uses
    # the leaf constant "Bar", it generates activerecord.attributes.bar.name —
    # which is used but absent from the locale and would be reported as missing.
    it "does not report bar.name as missing (correctly resolves Foo::Bar to activerecord.attributes.foo/bar)" do
      missing_keys = task.missing_locale_forest(locales: ["en"]).to_siblings

      expect(missing_keys["en.activerecord.attributes.bar.name"]).to be_nil
    end
  end

  describe "module-nested model calling human_attribute_name without explicit receiver" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en],
        search: {paths: %w[app/], mode: "rails"}
      }.to_yaml,
      "app/models/foo/bar.rb" => <<~RUBY,
        module Foo
          class Bar < ApplicationRecord
            def label
              human_attribute_name(:name)
            end
          end
        end
      RUBY
      "config/locales/en.yml" => {
        "en" => {
          "activerecord" => {
            "attributes" => {"foo/bar" => {"name" => "Name"}}
          }
        }
      }.to_yaml
    )

    # Without explicit receiver, current_class.path is used to build the model key.
    # It must join namespace segments with "/" (foo/bar) not "." (foo.bar),
    # otherwise Rails' actual key activerecord.attributes.foo/bar.name is not found
    # and reported as falsely missing.
    it "does not report foo/bar.name as missing when human_attribute_name is called without receiver" do
      missing_keys = task.missing_locale_forest(locales: ["en"]).to_siblings

      expect(missing_keys["en.activerecord.attributes.foo/bar.name"]).to be_nil
    end

    it "does not generate a dot-separated key activerecord.attributes.foo.bar.name" do
      missing_keys = task.missing_locale_forest(locales: ["en"]).to_siblings

      expect(missing_keys["en.activerecord.attributes.foo.bar.name"]).to be_nil
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/739
  describe "STI models with Prism scanner (rails)" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en],
        search: {paths: %w[app/], mode: "rails"}
      }.to_yaml,
      "app/models/base_record.rb" => <<~RUBY,
        class BaseRecord < ApplicationRecord
          primary_abstract_class
        end
      RUBY
      "app/models/location.rb" => <<~RUBY,
        class Location < BaseRecord
        end
      RUBY
      "app/models/datacenter.rb" => <<~RUBY,
        class Datacenter < Location
        end
      RUBY
      "app/models/rack.rb" => <<~RUBY,
        class Rack < Datacenter
        end
      RUBY
      "app/models/infra/location.rb" => <<~RUBY,
        module Infra
          class Location < ApplicationRecord
          end
        end
      RUBY
      "app/models/infra/datacenter.rb" => <<~RUBY,
        module Infra
          class Datacenter < Location
          end
        end
      RUBY
      "app/models/infra/anchored_datacenter.rb" => <<~RUBY,
        module Infra
          class AnchoredDatacenter < ::Location
          end
        end
      RUBY
      "app/controllers/datacenters_controller.rb" => <<~RUBY,
        class DatacentersController < ApplicationController
          def show
            Datacenter.human_attribute_name(:identifier)
          end
        end
      RUBY
      "app/views/datacenters/show.html.erb" => <<~ERB,
        <%= Datacenter.human_attribute_name(:identifier) %>
        <%= Datacenter.human_attribute_name(:missing_attr) %>
        <%= Datacenter.human_attribute_name(:abstract_only) %>
        <%= Rack.human_attribute_name(:identifier) %>
        <%= Datacenter.model_name.human %>
        <%= Infra::Datacenter.human_attribute_name(:region) %>
        <%= Infra::AnchoredDatacenter.human_attribute_name(:identifier) %>
      ERB
      "config/locales/en.yml" => {
        "en" => {
          "activerecord" => {
            "models" => {
              "location" => {"one" => "Location", "other" => "Locations"}
            },
            "attributes" => {
              "base_record" => {"abstract_only" => "Abstract"},
              "location" => {"identifier" => "Identifier"},
              "infra/location" => {"region" => "Region"}
            }
          }
        }
      }.to_yaml
    )

    it "resolves inherited attribute and model translations across files and stops at abstract classes" do
      missing = task.missing_locale_forest(locales: ["en"]).to_siblings.key_names(root: true)

      expect(missing).to contain_exactly(
        "en.activerecord.attributes.datacenter.missing_attr",
        "en.activerecord.attributes.datacenter.abstract_only"
      )
    end

    it "handles non-UTF-8 Ruby files while collecting the model hierarchy" do
      File.binwrite(
        "app/models/legacy_record.rb",
        "# encoding: ISO-8859-1\nclass LegacyRecord < Location\n  LABEL = \"caf\xE9\"\nend\n".b
      )
      File.write(
        "app/views/datacenters/legacy.html.erb",
        "<%= LegacyRecord.human_attribute_name(:identifier) %>\n"
      )

      missing = task.missing_locale_forest(locales: ["en"]).to_siblings.key_names(root: true)

      expect(missing).to contain_exactly(
        "en.activerecord.attributes.datacenter.missing_attr",
        "en.activerecord.attributes.datacenter.abstract_only"
      )
    end
  end

  describe "with data.read paths that lack %{locale}" do
    before do
      TestCodebase.setup(
        "config/locales/en.yml" => {"en" => {"hello" => "Hello", "bye" => "Bye", "apples" => {"one" => "Apple"}}}.to_yaml,
        "config/locales/fr.yml" => {"fr" => {"hello" => "Bonjour"}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"hello" => "Hallo", "extra" => "Extra", "cherries" => {"one" => "Kirsche"}}}.to_yaml
      )
    end

    after { TestCodebase.teardown }

    def in_task(locales)
      TestCodebase.in_test_app_dir do
        yield I18n::Tasks::BaseTask.new(locales: locales, data: {read: ["config/locales/*.yml"]})
      end
    end

    it "leaves out the locales missing from the locales setting" do
      missing = in_task(%w[en fr]) { |task| task.missing_diff_locale_forest(task.locales).to_siblings.to_hash }
      expect(missing).to eq("fr" => {"bye" => "Bye", "apples" => {"one" => "Apple"}})
    end

    it "compares each locale with its own keys only" do
      missing = in_task(%w[en fr de]) { |task| task.missing_diff_locale_forest(%w[fr]).to_siblings.to_hash }
      expect(missing).to eq("fr" => {"bye" => "Bye", "apples" => {"one" => "Apple"}})
    end

    it "checks the plural forms of the locale's own keys only" do
      missing = in_task(%w[en fr]) { |task| task.missing_plural_locale_forest([:en]).to_siblings.to_hash }
      expect(missing).to eq("en" => {"apples" => {"one" => "Apple"}})
    end
  end

  describe "plural forms at the top level of a locale" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en ru]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"one" => "One", "other" => "Other"}}.to_yaml,
      "config/locales/ru.yml" => {"ru" => {"one" => "Один"}}.to_yaml
    )

    # They are keys of the locale, not a plural group: the locale itself is not reported.
    it "are not a plural group" do
      expect(task.missing_locale_forest(types: %i[plural]).key_count).to eq 0
    end
  end

  describe "add-missing with the Prism scanner" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en",
        "locales" => ["en"],
        "search" => {"paths" => ["app/"], "mode" => "rails"}
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {"present" => "Present"}}.to_yaml,
      "app/models/user.rb" => <<~RUBY,
        class User
          def greeting
            t("present") + t("users.abs", default: "Hello there") + t("users.plain")
          end
        end
      RUBY
      "app/views/users/show.html.erb" => %(<h1><%= t(".title", default: "Profile") %></h1>\n)
    )

    it "writes the default: text as the value" do
      TestCodebase.run_cmd "add-missing"
      TestCodebase.in_test_app_dir do
        expect(YAML.load_file("config/locales/en.yml")["en"]["users"]).to eq(
          "abs" => "Hello there", "plain" => "Plain", "show" => {"title" => "Profile"}
        )
      end
    end
  end

  # With Prism, `missing` skips the plural groups that lack forms in the base locale too, when the source only uses
  # them without `count:`. See I18n::Tasks::PluralUsage.
  describe "plural groups used without count: (Prism)" do
    let(:search) { {"paths" => ["app/"], "mode" => "rails"} }
    let(:en) do
      {
        "items" => {"one" => "Item"},
        "sizes" => {"one" => "Small", "two" => "Large"},
        "labels" => {"one" => "Label"},
        "unused" => {"one" => "Unused"},
        "label_ref" => :labels,
        "shop" => {"book" => {"one" => "Book"}, "pen" => {"title" => {"one" => "Pen"}}},
        "complete" => {"one" => "One", "other" => "Other"}
      }
    end
    let(:app_files) { {} }

    in_test_app do
      {
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en ru], "search" => search}.to_yaml,
        "config/locales/en.yml" => {"en" => en}.to_yaml,
        "config/locales/ru.yml" => {"ru" => {"complete" => {"one" => "Один", "other" => "Другое"}}}.to_yaml,
        **app_files
      }
    end

    # @return [Array<String>] the plural groups reported as missing forms in the locale
    def missing_plural_groups(locale = "en")
      forest = I18n::Tasks::BaseTask.new.missing_plural_locale_forest([locale])
      # Each reported group is a leaf whose value holds the forms it has
      forest.to_siblings.leaves.map { |node| node.full_key.delete_prefix("#{locale}.") }.sort
    end

    def model(body)
      {"app/models/item.rb" => "class Item\n  def x\n#{body.gsub(/^/, "    ")}\n  end\nend\n"}
    end

    context "with groups used only without count:" do
      let(:app_files) { model(%(t("items")\nt("sizes.one")\nt("sizes.two")\nt("complete"))) }

      it "skips them, as a group or by its forms, and reports the others" do
        expect(missing_plural_groups).to eq(%w[labels shop.book shop.pen.title unused])
      end

      it "reports a group complete in the base locale that another locale lacks forms of" do
        expect(missing_plural_groups("ru")).to include("complete")
      end
    end

    context "with a group used in ERB only without count:" do
      let(:app_files) { {"app/views/items/index.html.erb" => %(<%= t("items") %>\n)} }

      it "skips it" do
        expect(missing_plural_groups).not_to include("items")
      end
    end

    context "with a group used with count:" do
      let(:app_files) { model(%(t("items", count: n)\nt("sizes.one")\nt(:sizes, count: 2))) }

      it "reports it, even when also used without count:" do
        expect(missing_plural_groups).to include("items", "sizes")
      end
    end

    context "with options that may hold count:" do
      let(:app_files) { model(%(t("items", **opts)\nt("labels", opts))) }

      it "reports the groups" do
        expect(missing_plural_groups).to include("items", "labels")
      end
    end

    context "with a group used only through a magic comment" do
      let(:app_files) { model(%(t("sizes")\n# i18n-tasks-use t("items")\nfoo)) }

      it "reports it, as the comment does not say how it is used" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with a group used in a file read by the pattern scanner" do
      let(:app_files) { model(%(t("items"))).merge("app/views/items/index.html.haml" => %(= t("items")\n)) }

      it "reports it, as that scanner does not tell whether count: is passed" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with a reference to a group" do
      context "when used without count:" do
        let(:app_files) { model(%(t("label_ref"))) }

        it "skips the group it points to" do
          expect(missing_plural_groups).not_to include("labels")
        end
      end

      context "when used with count:" do
        let(:app_files) { model(%(t("labels")\nt("label_ref", count: 2))) }

        it "reports the group it points to" do
          expect(missing_plural_groups).to include("labels")
        end
      end
    end

    context "with calls that may look a group up with count: without using it" do
      let(:app_files) do
        model(<<~'RUBY')
          t("items")
          t("sizes")
          t("labels")
          t("shop.book")
          t("unused")
          t("nope", default: :items, count: 2)
          helpers.t("sizes", count: 2)
          I18n.t([:labels, :other], count: 2)
          t("shop.#{kind}", count: 2)
          I18n.send(:t, "unused", count: 2)
        RUBY
      end

      it "reports the groups they may look up" do
        expect(missing_plural_groups).to include("items", "sizes", "labels", "shop.book", "unused")
      end

      it "names the dynamic call with --verbose" do
        task = I18n::Tasks::BaseTask.new
        messages = []
        allow(task).to receive(:log_verbose) { |message = nil| messages << message }
        task.missing_plural_locale_forest(%w[en])
        expect(messages).to include(
          "Checks the plural forms of shop.book: app/models/item.rb:11 may look it up as shop.\#{kind} with count:"
        )
      end
    end

    # A call with count: whose key has no static text may use any key. It does not keep every group in the report:
    # a group it would use with count: lacks forms in the base locale, so the call would likely miss a form there too.
    describe "a call with count: whose key cannot be read" do
      shared_examples "keeps the skip" do
        it "skips groups used only without count:" do
          expect(missing_plural_groups).not_to include("items")
        end
      end

      context "when it is t(key, count: n)" do
        let(:app_files) { model(%(t("items"))).merge("app/models/other.rb" => "t(key, count: n)\n") }

        include_examples "keeps the skip"
      end

      context "when it is in ERB" do
        let(:app_files) do
          model(%(t("items"))).merge("app/views/a/b.html.erb" => %(<%= t(key, count: n) %>\n))
        end

        include_examples "keeps the skip"
      end

      context "when it is a wrapper passing **opts" do
        let(:app_files) do
          model(%(t("items"))).merge("app/helpers/tr_helper.rb" => "def tr(key, **opts) = I18n.t(key, **opts)\n")
        end

        include_examples "keeps the skip"
      end

      context "when it is t(*args)" do
        let(:app_files) { model(%(t("items"))).merge("app/models/other.rb" => "t(*args)\n") }

        include_examples "keeps the skip"
      end

      context "when the key is interpolated without static text" do
        let(:app_files) { model(%(t("items")\nt("\#{key}", count: n))) }

        include_examples "keeps the skip"
      end
    end

    context "with search.strict: false" do
      let(:search) { {"paths" => ["app/"], "mode" => "rails", "strict" => false} }
      let(:app_files) { model(%(t("items")\nt("shop.\#{type}", count: n)\nt("shop.book")\nt(key, count: n))) }

      it "decides the same way" do
        expect(missing_plural_groups).to include("shop.book")
        expect(missing_plural_groups).not_to include("items")
      end

      it "keeps unreadable keys out of the used keys" do
        expect(I18n::Tasks::BaseTask.new.used_tree.key_names).to contain_exactly("items", "shop.\#{type}", "shop.book")
      end
    end

    context "with a scanner listed by its class name only" do
      let(:search) { {"paths" => ["app/"], "scanners" => ["::I18n::Tasks::Scanners::RubyScanner"]} }
      let(:app_files) { model(%(t("items"))) }

      it "reports every plural group, as without Prism" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with search.plural_usage: false" do
      let(:search) { {"paths" => ["app/"], "mode" => "rails", "plural_usage" => false} }
      let(:app_files) { model(%(t("items"))) }

      it "reports every plural group" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "without Prism" do
      let(:search) { {"paths" => ["app/"]} }
      let(:app_files) { model(%(t("items"))) }

      it "reports every plural group" do
        expect(missing_plural_groups).to include("items")
      end
    end
  end

  # The Prism scanner gives each usage the keys it may use, as they are in the source
  describe "a reference key that only the base locale has, with Prism" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de fr],
                                  "search" => {"paths" => ["app/"], "mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {
        "en" => {"link" => :target, "target" => "Target", "section_link" => :section, "section" => {"title" => "Title"}}
      }.to_yaml,
      "config/locales/de.yml" => {"de" => {"target" => "Ziel", "section" => {"title" => "Titel"}}}.to_yaml,
      "config/locales/fr.yml" => {"fr" => {}}.to_yaml,
      "app/models/a.rb" => %(I18n.t("link")\nI18n.t("section_link.title")\n)
    )

    it "does not report the translated target as missing" do
      missing = I18n::Tasks::BaseTask.new.missing_locale_forest(types: %i[used]).to_siblings
      expect(missing.key_names(root: true)).to contain_exactly(
        "de.link", "de.section_link", "fr.link", "fr.section_link", "fr.target", "fr.section.title"
      )
    end

    it "keeps the reference and the translated target when adding the missing keys" do
      silence_stderr { capture_stdout { TestCodebase.run_cli("add-missing") } }
      expect(YAML.unsafe_load_file("config/locales/en.yml")["en"]).to include("section_link" => :section)
      expect(YAML.unsafe_load_file("config/locales/de.yml")["de"]).to include("target" => "Ziel", "section" => {"title" => "Titel"})
    end
  end

  describe "references that differ between locales or have no target, with Prism" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                  "search" => {"paths" => ["app/"], "mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"group" => :one, "one" => {"title" => "Title"}, "dead" => :nowhere}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"group" => :two, "two" => {"title" => "Titel"}, "dead" => :nowhere}}.to_yaml,
      "app/models/a.rb" => %(I18n.t("group.title")\nI18n.t("dead")\n)
    )

    it "reports the targets without a value, not the reference keys" do
      missing = silence_stderr { I18n::Tasks::BaseTask.new.missing_locale_forest(types: %i[used]).to_siblings }
      expect(missing.key_names(root: true)).to contain_exactly("en.nowhere", "de.nowhere")
    end
  end

  describe "a reference to a key below another reference, with Prism" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                  "search" => {"paths" => ["app/"], "mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {
        "en" => {"link" => :"alias.title", "alias" => :section, "section" => {"title" => "Title", "text" => "Text"}}
      }.to_yaml,
      "config/locales/de.yml" => {
        "de" => {"link" => :"alias.title", "alias" => :section, "section" => {"title" => "Titel"}}
      }.to_yaml,
      "app/models/a.rb" => %(I18n.t("link")\nI18n.t("alias.text")\n)
    )

    it "reports the key that I18n reads" do
      missing = I18n::Tasks::BaseTask.new.missing_locale_forest(types: %i[used]).to_siblings
      expect(missing.key_names(root: true)).to contain_exactly("de.section.text")
    end

    it "keeps the references when adding the missing keys" do
      silence_stderr { capture_stdout { TestCodebase.run_cli("add-missing") } }
      expect(YAML.unsafe_load_file("config/locales/de.yml")["de"]).to eq(
        "link" => :"alias.title", "alias" => :section, "section" => {"title" => "Titel", "text" => "Text"}
      )
    end

    it "shows the key in the source and the target that I18n reads" do
      %w[en de].each do |locale|
        path = "config/locales/#{locale}.yml"
        File.write(path, File.read(path).sub(/^  link:.*$/, "  link: :alias"))
      end
      File.write("app/models/a.rb", %(I18n.t("link.text")\n))
      output = capture_stdout { silence_stderr { TestCodebase.run_cli("missing") } }
      expect(output).to match(/ link\.text .*\n.* section /)
    end

    it "does not report the key if it is ignored" do
      File.write("config/i18n-tasks.yml", File.read("config/i18n-tasks.yml") + "ignore_missing: [section.text]\n")
      File.write("app/models/a.rb", %(I18n.t("alias.text")\n))
      expect(I18n::Tasks::BaseTask.new.missing_locale_forest(types: %i[used]).to_siblings).to be_empty
    end
  end
end
