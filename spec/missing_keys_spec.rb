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

  describe "plural detection from scanner" do
    let(:i18n) { I18n::Tasks::BaseTask.new }
    let(:plural_config) do
      {
        en: {
          i18n: {
            plural: {
              keys: %i[one other],
              rule: -> {}
            }
          }
        }
      }
    end
    let(:locale_data_with_partial_plural) do
      {"en" => {"en" => {"foo" => {"one" => "One"}}}}
    end

    before do
      allow(i18n).to receive_messages(load_rails_i18n_pluralization!: plural_config, external_key?: false, ignore_key?: false)
      allow(i18n).to receive(:prism_scanner_active?).and_return(true)
      allow(i18n).to receive(:data) do
        double("data").tap do |d| # rubocop:disable RSpec/VerifiedDoubles
          allow(d).to receive(:[]) do |locale|
            ::I18n::Tasks::Data::Tree::Siblings.from_nested_hash(
              locale_data_with_partial_plural[locale] || {}
            )
          end
        end
      end
    end

    def make_plural_source_map(key, plural_value)
      occ = ::I18n::Tasks::Scanners::Results::Occurrence.new(
        path: "app/views/example.html.erb",
        line: "t('#{key}')",
        pos: 0, line_pos: 0, line_num: 1,
        raw_key: key,
        plural: plural_value
      )
      {key => [occ]}
    end

    context "when a key is used only without count: (Prism scanner, plural: false)" do
      it "does not report missing plural forms" do
        allow(i18n).to receive(:source_key_occurrences_map).and_return(make_plural_source_map("foo", false))

        missing = i18n.missing_plural_forest(%w[en])
        expect(missing.leaves.to_a).to be_empty
      end
    end

    context "when a key is used with count: (Prism scanner, plural: true)" do
      it "reports missing plural forms" do
        allow(i18n).to receive(:source_key_occurrences_map).and_return(make_plural_source_map("foo", true))

        missing = i18n.missing_plural_forest(%w[en])
        missing_keys = missing.leaves.map { |l| l.full_key(root: false) }
        expect(missing_keys).to include("foo")
      end
    end

    context "when a key is not in the source" do
      it "still reports missing plural forms (conservative: absent keys are always checked)" do
        allow(i18n).to receive(:source_key_occurrences_map).and_return({})

        missing = i18n.missing_plural_forest(%w[en])
        missing_keys = missing.leaves.map { |l| l.full_key(root: false) }
        expect(missing_keys).to include("foo")
      end
    end

    context "when scanner produces nil plural (non-Prism scanner)" do
      it "still reports missing plural forms (backward-compatible behavior)" do
        allow(i18n).to receive(:source_key_occurrences_map).and_return(make_plural_source_map("foo", nil))

        missing = i18n.missing_plural_forest(%w[en])
        missing_keys = missing.leaves.map { |l| l.full_key(root: false) }
        expect(missing_keys).to include("foo")
      end
    end

    it "does not scan source files without Prism" do
      allow(i18n).to receive(:prism_scanner_active?).and_return(false)

      expect(i18n).not_to receive(:source_key_occurrences_map)

      i18n.missing_plural_forest(%w[en])
    end

    describe "#source_key_occurrences_map" do
      def occurrence_for(key, candidate_keys: [key])
        ::I18n::Tasks::Scanners::Results::Occurrence.new(
          path: "app/views/example.html.erb",
          line: "t('#{key}')",
          pos: 0, line_pos: 0, line_num: 1,
          raw_key: key,
          candidate_keys: candidate_keys
        )
      end

      def used_tree_from(*key_occurrences)
        children = ::I18n::Tasks::Data::Tree::Siblings.from_key_occurrences(key_occurrences)
        ::I18n::Tasks::Data::Tree::Node.new(key: "used", children: children).to_siblings
      end

      it "includes occurrences on parent nodes" do
        parent_occurrence = occurrence_for("foo")
        child_occurrence = occurrence_for("foo.one")
        tree = used_tree_from(
          ::I18n::Tasks::Scanners::Results::KeyOccurrences.new(key: "foo", occurrences: [parent_occurrence]),
          ::I18n::Tasks::Scanners::Results::KeyOccurrences.new(key: "foo.one", occurrences: [child_occurrence])
        )
        allow(i18n).to receive_messages(used_in_source_tree: tree, used_tree: tree)

        expect(i18n.send(:source_key_occurrences_map)["foo"]).to include(parent_occurrence)
      end

      it "indexes resolved keys without replacing direct occurrences" do
        direct_occurrence = occurrence_for("foo")
        resolved_occurrence = occurrence_for("label", candidate_keys: ["label"])
        source_tree = used_tree_from(
          ::I18n::Tasks::Scanners::Results::KeyOccurrences.new(key: "foo", occurrences: [direct_occurrence])
        )
        resolved_tree = used_tree_from(
          ::I18n::Tasks::Scanners::Results::KeyOccurrences.new(key: "foo", occurrences: [resolved_occurrence])
        )
        allow(i18n).to receive_messages(used_in_source_tree: source_tree, used_tree: resolved_tree)

        expect(i18n.send(:source_key_occurrences_map)["foo"]).to contain_exactly(direct_occurrence, resolved_occurrence)
      end
    end

    it "matches dynamic keys with braces in their interpolation" do
      dynamic_key = "items.\#{ {type: :book}[:type] }"
      allow(i18n).to receive_messages(
        expr_key_patterns: {dynamic_key => "items.*:"},
        source_key_occurrences_map: make_plural_source_map(dynamic_key, false)
      )

      expect(i18n.send(:key_used_only_without_count?, "items.book")).to be(true)
      expect(i18n.send(:key_used_only_without_count?, "items.book.title")).to be(false)
    end

    it "checks every key when a call with count: has a key with no static text" do
      allow(i18n).to receive(:source_key_occurrences_map).and_return(
        make_plural_source_map("foo", false).merge(make_plural_source_map("\#{key}", true))
      )

      expect(i18n.send(:key_used_only_without_count?, "foo")).to be(false)
    end

    it "checks keys at any depth below a dynamic key used with count:" do
      allow(i18n).to receive(:source_key_occurrences_map).and_return(
        make_plural_source_map("items.book.title", false)
          .merge(make_plural_source_map("other", false))
          .merge(make_plural_source_map("items.\#{type}", true))
      )

      expect(i18n.send(:key_used_only_without_count?, "items.book.title")).to be(false)
      expect(i18n.send(:key_used_only_without_count?, "other")).to be(true)
    end
  end
end
