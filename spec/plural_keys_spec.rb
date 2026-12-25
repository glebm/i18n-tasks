# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Plural keys" do
  let(:task) { I18n::Tasks::BaseTask.new }

  let(:base_keys) do
    {
      regular_key: "a",

      plural_key: {
        one: "one",
        other: "%{count}"
      },

      not_really_plural: {
        one: "a",
        green: "b"
      },

      nested: {
        plural_key: {
          zero: "none",
          one: "one",
          other: "%{count}"
        }
      },

      ignored_pattern: {
        plural_key: {
          other: "%{count}"
        }
      },

      explicit_0_1_rules: {
        "0": "explicit zero",
        "1": "explicit one",
        one: "one",
        other: "%{count}"
      }
    }
  end

  in_test_app do
    {
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en ar],
        ignore_missing: ["ignored_pattern.*"]
      }.to_yaml,
      "config/locales/en.yml" => {en: base_keys}.to_yaml,
      "config/locales/ar.yml" => {ar: base_keys}.to_yaml
    }
  end

  describe "#plural_group_of" do
    it "gives the group of each plural form, and nil for other keys" do
      groups = {}
      task.data["en"]["en"].children.select_key_paths do |path, node|
        groups[path.to_s] = task.plural_group_of(path, node)&.to_s
        true
      end
      expect(groups).to include(
        "regular_key" => nil, "plural_key.one" => "plural_key", "not_really_plural.one" => nil,
        "nested.plural_key.zero" => "nested.plural_key", "explicit_0_1_rules.0" => "explicit_0_1_rules",
        "explicit_0_1_rules.other" => "explicit_0_1_rules"
      )
    end
  end

  describe "#each_plural_group" do
    it "yields the path and node of each group" do
      groups = {}
      task.each_plural_group(task.data["en"]["en"].children) { |path, node| groups[path.to_s] = node.children.map(&:key) }
      expect(groups).to eq(
        "plural_key" => %w[one other], "nested.plural_key" => %w[zero one other],
        "ignored_pattern.plural_key" => %w[other], "explicit_0_1_rules" => %w[0 1 one other]
      )
    end
  end

  describe "#depluralize_key" do
    it "depluralizes plural keys" do
      expect(depluralize("plural_key.one")).to eq("plural_key")
    end

    it "ignores regular keys" do
      expect(depluralize("regular_key")).to eq("regular_key")
    end

    it "ignores keys that look like plural but are not" do
      expect(depluralize("not_really_plural.one")).to eq("not_really_plural.one")
    end

    it "ignores `0` and `1` explicit rules" do
      expect(depluralize("explicit_0_1_rules.0")).to eq("explicit_0_1_rules.0")
      expect(depluralize("explicit_0_1_rules.1")).to eq("explicit_0_1_rules.1")
    end

    it "depluralizes keys that have explicit `0` and `1` rules siblings" do
      expect(depluralize("explicit_0_1_rules.other")).to eq("explicit_0_1_rules")
    end

    def depluralize(key)
      task.depluralize_key(key, "en")
    end
  end

  describe "#missing_plural_locale_forest" do
    it "returns keys with missing pluralizations" do
      wrong = task.missing_plural_locale_forest(%w[en ar]).to_siblings
      leaves = wrong.leaves.to_a

      expect(leaves.size).to eq 3
      expect(leaves[0].full_key).to eq "ar.plural_key"
      expect(leaves[0].data[:missing_keys]).to eq %i[zero two few many]
      expect(leaves[1].full_key).to eq "ar.nested.plural_key"
      expect(leaves[1].data[:missing_keys]).to eq %i[two few many]
      expect(leaves[2].full_key).to eq "ar.explicit_0_1_rules"
      expect(leaves[2].data[:missing_keys]).to eq %i[zero two few many]
    end
  end
end
