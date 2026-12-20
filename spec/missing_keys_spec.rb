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

  describe "Nested ActiveRecord model with Prism scanner (rails)" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en],
        search: {paths: %w[app/], prism: "rails"}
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
        search: {paths: %w[app/], prism: "rails"}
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
        search: {paths: %w[app/], prism: "rails"}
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
        "search" => {"paths" => ["app/"], "prism" => "rails"}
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

  # With Prism, `missing` skips the plural forms of a key that every call uses without `count:`.
  describe "plural forms of keys used without count: (Prism)" do
    let(:search) { {"paths" => ["app/"], "prism" => "rails"} }
    let(:locale) do
      {
        "items" => {"one" => "Item"},
        "labels" => {"one" => "Label"},
        "unused" => {"one" => "Unused"},
        "label_ref" => :labels,
        "shop" => {"book" => {"one" => "Book"}, "pen" => {"title" => {"one" => "Pen"}}}
      }
    end
    let(:app_files) { {} }

    in_test_app do
      {
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => search}.to_yaml,
        "config/locales/en.yml" => {"en" => locale}.to_yaml,
        **app_files
      }
    end

    # @return [Array<String>] the plural groups reported as missing forms in `en`
    def missing_plural_groups
      forest = I18n::Tasks::BaseTask.new.missing_plural_locale_forest(%w[en])
      # Each reported group is a leaf whose value holds the forms it has
      forest.to_siblings.leaves.map { |node| node.full_key.delete_prefix("en.") }.sort
    end

    def model(body)
      {"app/models/item.rb" => "class Item\n  def x\n#{body.gsub(/^/, "    ")}\n  end\nend\n"}
    end

    context "with a key used only without count:" do
      let(:app_files) { model(%(t("items")\nt("labels.one"))) }

      it "skips it, and still reports keys used another way or not at all" do
        expect(missing_plural_groups).to eq(%w[labels shop.book shop.pen.title unused])
      end
    end

    context "with a key used in ERB only without count:" do
      let(:app_files) { {"app/views/items/index.html.erb" => %(<%= t("items") %>\n)} }

      it "skips it" do
        expect(missing_plural_groups).not_to include("items")
      end
    end

    context "with a key used with count:" do
      let(:app_files) { model(%(t("items", count: n))) }

      it "reports it" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with a key used both with and without count:" do
      let(:app_files) { model(%(t("items")\nt(:items, count: 2))) }

      it "reports it" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with options that may hold count:" do
      let(:app_files) { model(%(t("items", **opts)\nt("labels", opts))) }

      it "reports the keys" do
        expect(missing_plural_groups).to include("items", "labels")
      end
    end

    context "with a key used only through a magic comment" do
      let(:app_files) { model(%(# i18n-tasks-use t("items")\nfoo)) }

      it "reports it, as the comment does not say how it is used" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with a key used in a file read by the pattern scanner" do
      let(:app_files) { {"app/views/items/index.html.haml" => %(= t("items")\n)} }

      it "reports it, as that scanner does not tell whether count: is passed" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with a reference to a key" do
      context "when used without count:" do
        let(:app_files) { model(%(t("label_ref"))) }

        it "skips the key it points to" do
          expect(missing_plural_groups).not_to include("labels")
        end
      end

      context "when used with count:" do
        let(:app_files) { model(%(t("labels")\nt("label_ref", count: 2))) }

        it "reports the key it points to" do
          expect(missing_plural_groups).to include("labels")
        end
      end
    end

    context "without Prism" do
      let(:search) { {"paths" => ["app/"]} }
      let(:app_files) { model(%(t("items"))) }

      it "reports every plural group" do
        expect(missing_plural_groups).to include("items")
      end
    end

    context "with search.strict: false" do
      let(:search) { {"paths" => ["app/"], "prism" => "rails", "strict" => false} }

      context "with a dynamic key used without count:" do
        let(:app_files) { model(%(t("shop.\#{ {type: :book}[:type] }"))) }

        it "skips the keys it matches, one segment deep" do
          expect(missing_plural_groups).to include("shop.pen.title")
          expect(missing_plural_groups).not_to include("shop.book")
        end
      end

      context "with a dynamic key used with count:" do
        let(:app_files) { model(%(t("shop.\#{type}", count: n)\nt("shop.pen.title")\nt("items"))) }

        it "reports the keys it matches at any depth" do
          expect(missing_plural_groups).to include("shop.book", "shop.pen.title")
          expect(missing_plural_groups).not_to include("items")
        end
      end
    end

    # A call that may pass count: with a key Prism cannot read may use any key, so it turns the skip off for the
    # whole app, whatever search.strict says.
    describe "a call that may pass count: with a key that cannot be read" do
      shared_examples "turns the skip off for every key" do
        it "reports keys that are only used without count:" do
          expect(missing_plural_groups).to include("items")
        end
      end

      context "when it is t(key, count: n)" do
        let(:app_files) { model(%(t("items"))).merge("app/models/other.rb" => "t(key, count: n)\n") }

        include_examples "turns the skip off for every key"
      end

      context "when it is in ERB" do
        let(:app_files) do
          model(%(t("items"))).merge("app/views/a/b.html.erb" => %(<%= t(key, count: n) %>\n))
        end

        include_examples "turns the skip off for every key"
      end

      context "when it is a wrapper passing **opts" do
        let(:app_files) do
          model(%(t("items"))).merge("app/helpers/tr_helper.rb" => "def tr(key, **opts) = I18n.t(key, **opts)\n")
        end

        include_examples "turns the skip off for every key"
      end

      context "when it is t(*args)" do
        let(:app_files) { model(%(t("items"))).merge("app/models/other.rb" => "t(*args)\n") }

        include_examples "turns the skip off for every key"
      end

      context "when the call does not pass count:" do
        let(:app_files) { model(%(t("items"))).merge("app/models/other.rb" => "t(key)\n") }

        it "keeps the skip" do
          expect(missing_plural_groups).not_to include("items")
        end
      end
    end
  end
end
