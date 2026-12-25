# frozen_string_literal: true

require "spec_helper"

# The task's queries return a LocaleForest, whose key paths keep blank segments (`nested: {"": }`) and dots in a
# segment (`"a.b"`). A key is found as itself, never as its parent or as a nested key of the same name.
# The command specs check only what the commands write: see spec/commands/special_keys_spec.rb.
RSpec.describe "Task queries with blank and dotted key segments" do
  let(:task) { I18n::Tasks::BaseTask.new }

  # Most groups have no source to scan: searching config/ keeps the task from warning that app/ does not exist.
  def self.config_yml(locales, search_paths: ["config/"])
    {"base_locale" => "en", "locales" => locales, "search" => {"paths" => search_paths}}.to_yaml
  end

  # @return [Array] [locale, segments, value] for each key of the forest. Also expects no mapping without keys under
  #   it, which the keys leave out but a report prints (`a: {}`).
  def keys_of(forest)
    forest.each_locale do |locale, tree|
      expect(tree.nodes.reject { |node| node.leaf? || node.children? }.map(&:full_key)).to be_empty,
        "empty mappings in #{locale}"
    end
    forest.keys.map { |locale, path, node| [locale, path.to_a, node.value] }
  end

  describe "with blank, dotted and same-value keys in two locales" do
    in_test_app(
      "config/i18n-tasks.yml" => config_yml(%w[en de]),
      "config/locales/en.yml" => {"en" => {
        "blank" => {"" => "hello %{object}", "safe" => "OK %{name}"},
        "same" => {"" => "Same"},
        "a.b" => "dotted %{x}",
        "a" => {"b" => "nested %{y}"}
      }}.to_yaml,
      "config/locales/de.yml" => {"de" => {
        "blank" => {"" => "hallo %{objekt}", "safe" => "OK %{name}"},
        "same" => {"" => "Same"},
        "a.b" => "punktiert",
        "a" => {"b" => "verschachtelt %{y}"}
      }}.to_yaml
    )

    it "#inconsistent_interpolations_locale_forest finds exactly the inconsistent keys" do
      expect(keys_of(task.inconsistent_interpolations_locale_forest)).to contain_exactly(
        ["de", ["blank", ""], "hallo %{objekt}"],
        ["de", ["a.b"], "punktiert"]
      )
    end

    it "#eq_base_locale_forest finds exactly the keys with the same value" do
      expect(keys_of(task.eq_base_locale_forest)).to contain_exactly(
        ["de", %w[blank safe], "OK %{name}"],
        ["de", ["same", ""], "Same"]
      )
    end

    it "#missing_locale_forest finds no keys" do
      expect(task.missing_locale_forest).to be_empty
    end
  end

  describe "a dotted key without a nested key of the same name" do
    in_test_app(
      "config/i18n-tasks.yml" => config_yml(%w[en de]),
      "config/locales/en.yml" => {"en" => {"a.b" => "dotted", "a" => {"c" => "nested"}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a.b" => "punktiert", "a" => {"c" => "verschachtelt"}}}.to_yaml
    )

    it "#missing_locale_forest finds it in the other locale" do
      expect(task.missing_locale_forest).to be_empty
    end
  end

  describe "a blank top-level key" do
    in_test_app(
      "config/i18n-tasks.yml" => config_yml(%w[en de]),
      "config/locales/en.yml" => {"en" => {"" => "Blank", "title" => "Title"}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"title" => "Titel"}}.to_yaml
    )

    it "#missing_locale_forest finds it" do
      expect(keys_of(task.missing_locale_forest(types: %w[diff]))).to eq [["de", [""], "Blank"]]
    end

    it "#eq_base_locale_forest does not ignore it" do
      File.write("config/locales/de.yml", {"de" => {"" => "Blank", "title" => "Titel"}}.to_yaml)
      expect(keys_of(task.eq_base_locale_forest)).to eq [["de", [""], "Blank"]]
    end
  end

  describe "a dotted key the base locale has only nested" do
    in_test_app(
      "config/i18n-tasks.yml" => config_yml(%w[en de]),
      "config/locales/en.yml" => {"en" => {"a" => {"b" => "nested"}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a.b" => "punktiert", "a" => {"b" => "verschachtelt"}}}.to_yaml
    )

    it "#prunable_locale_forest finds it" do
      forest = task.prunable_locale_forest(base_locale: "en", locales: %w[de])
      expect(keys_of(forest)).to eq [["de", ["a.b"], "punktiert"]]
    end
  end

  describe "explicit 0 and 1 plural forms" do
    in_test_app(
      "config/i18n-tasks.yml" => config_yml(%w[en de ru]),
      "config/locales/en.yml" => {"en" => {
        "x" => {"0" => "none", "one" => "one", "other" => "many"}, "y" => {"1" => "single", "other" => "more"}
      }}.to_yaml,
      "config/locales/de.yml" => {"de" => {"x" => {"one" => "eins", "other" => "viele"}}}.to_yaml,
      "config/locales/ru.yml" => {"ru" => {"x" => {"one" => "a", "other" => "b"}, "y" => {"other" => "c"}}}.to_yaml
    )

    it "#missing_locale_forest finds them only when the whole group is missing" do
      expect(keys_of(task.missing_locale_forest(types: %w[diff]))).to eq [["de", %w[y 1], "single"], ["de", %w[y other], "more"]]
    end

    it "#missing_locale_forest finds the forms the locale needs when it also lacks an explicit form" do
      group = task.missing_locale_forest(locales: %w[ru])["ru"].dig("x")
      expect(group).to be_leaf
      expect(group.data).to include(type: :missing_plural, missing_keys: %i[few many])
    end

    it "#prunable_locale_forest keeps them when the base locale has the group" do
      # `de` as the base: it has `x`, but not `x.0`
      forest = task.prunable_locale_forest(base_locale: "de", locales: %w[en])
      expect(keys_of(forest)).to eq [["en", %w[y 1], "single"], ["en", %w[y other], "more"]]
    end
  end

  describe "plural groups under blank and dotted keys" do
    in_test_app do
      plural = {"one" => "%{count} thing", "other" => "%{count} things"}
      {
        "config/i18n-tasks.yml" => self.class.config_yml(%w[en de]),
        "config/locales/en.yml" => {"en" => {"" => plural, "nested" => {"" => plural}, "a.b" => plural}}.to_yaml,
        "config/locales/de.yml" => {"de" => {
          "" => {"one" => "eins"}, "nested" => {"" => {"one" => "eins"}}, "a.b" => {"one" => "eins"}
        }}.to_yaml
      }
    end

    it "#missing_locale_forest diff finds the plural forms each group has" do
      expect(task.missing_locale_forest(types: %w[diff])).to be_empty
    end
  end

  describe "with empty mappings" do
    in_test_app(
      "config/i18n-tasks.yml" => config_yml(%w[en de]),
      "config/locales/en.yml" => {"en" => {"section" => {"title" => "Hello %{name}"}, "empty" => {}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"section" => {}, "empty" => {}}}.to_yaml
    )

    it "#eq_base_locale_forest does not find them" do
      expect(task.eq_base_locale_forest).to be_empty
    end

    it "#inconsistent_interpolations_locale_forest does not find them" do
      expect(task.inconsistent_interpolations_locale_forest).to be_empty
    end
  end

  describe "unused with blank and dotted keys" do
    in_test_app(
      "config/i18n-tasks.yml" => config_yml(%w[en], search_paths: ["app/"]),
      "config/locales/en.yml" => {"en" => {
        "a.b" => "dotted",
        "a" => {"b" => "nested"},
        "nested" => {"" => "Blank", "x" => "X"}
      }}.to_yaml,
      "app/a.rb" => 't("a.b")' + "\n" + 't("nested")'
    )

    # I18n looks `t("a.b")` up as `a: {b: }`: it never finds the dotted key.
    it "#unused_locale_forest finds a dotted key that is used only as a nested key" do
      expect(keys_of(task.unused_locale_forest)).to eq [["en", ["a.b"], "dotted"]]
    end
  end
end
