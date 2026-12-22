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

  describe "#required_plural_forms" do
    it "are the forms that the locale's rule selects for whole numbers" do
      expect(task.required_plural_forms("en")).to eq %i[one other]
      expect(task.required_plural_forms("hr")).to eq %i[one few other]
      expect(task.required_plural_forms("ar")).to eq %i[zero one two few many other]
      # `other` is for decimals only
      expect(task.required_plural_forms("pl")).to eq %i[one few many]
      expect(task.required_plural_forms("xx")).to eq []
    end

    it "do not include a form whose only count has an explicit form" do
      expect(task.required_plural_forms("en", %w[1 other])).to eq %i[other]
      # one: 0 and 1
      expect(task.required_plural_forms("fr", %w[1 other])).to eq %i[one other]
      expect(task.required_plural_forms("fr", %w[0 1 other])).to eq %i[other]
      expect(task.required_plural_forms("fr", %w[zero 1 other])).to eq %i[other]
      # one: 1, 21, 31, ...
      expect(task.required_plural_forms("ru", %w[1 few many])).to eq %i[one few many]
      # zero: 0
      expect(task.required_plural_forms("ar", %w[0 1])).to eq %i[two few many other]
    end

    it "are those that rails-i18n lists when its rule cannot be called" do
      allow(task).to receive(:rails_i18n_plural_config).and_return({keys: %i[one other], rule: nil})
      expect(task.required_plural_forms("en", %w[1])).to eq %i[one other]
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
      expect(leaves[2].data[:missing_keys]).to eq %i[two few many]
    end
  end
end
