# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Ignore Missing" do
  let(:task) { I18n::Tasks::BaseTask.new }

  describe "with per-locale syntax" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en es fr de],
        ignore_missing: {
          "all" => ["common.ignored_for_all"],
          "es" => ["specific.ignored_for_es"],
          "es,fr" => ["specific.ignored_for_es_and_fr"]
        }
      }.to_yaml,
      "config/locales/en.yml" => {
        "en" => {
          "common" => {
            "ignored_for_all" => "Text",
            "not_ignored" => "Text"
          },
          "specific" => {
            "ignored_for_es" => "Text",
            "ignored_for_es_and_fr" => "Text"
          }
        }
      }.to_yaml,
      "config/locales/es.yml" => {"es" => {}}.to_yaml,
      "config/locales/fr.yml" => {"fr" => {}}.to_yaml,
      "config/locales/de.yml" => {"de" => {}}.to_yaml
    )

    it "ignores keys specified for all locales" do
      missing_keys = task.missing_locale_forest(locales: ["es", "fr"]).to_siblings

      expect(missing_keys["es.common.ignored_for_all"]).to be_nil
      expect(missing_keys["fr.common.ignored_for_all"]).to be_nil
      expect(missing_keys["es.common.not_ignored"]).not_to be_nil
      expect(missing_keys["fr.common.not_ignored"]).not_to be_nil
    end

    it "ignores keys specified for specific locale (es only)" do
      missing_keys = task.missing_locale_forest(locales: ["es", "fr"]).to_siblings

      expect(missing_keys["es.specific.ignored_for_es"]).to be_nil
      expect(missing_keys["fr.specific.ignored_for_es"]).not_to be_nil
    end

    it "ignores keys specified for multiple locales (es,fr)" do
      missing_keys = task.missing_locale_forest(locales: ["es", "fr", "de"]).to_siblings

      expect(missing_keys["es.specific.ignored_for_es_and_fr"]).to be_nil
      expect(missing_keys["fr.specific.ignored_for_es_and_fr"]).to be_nil
      expect(missing_keys["de.specific.ignored_for_es_and_fr"]).not_to be_nil
    end
  end

  describe "backward compatibility with array syntax" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en es],
        ignore_missing: ["common.ignored"]
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {"common" => {"ignored" => "Text"}}}.to_yaml,
      "config/locales/es.yml" => {"es" => {}}.to_yaml
    )

    it "still works with array syntax" do
      missing_keys = task.missing_locale_forest(locales: ["es"]).to_siblings

      expect(missing_keys["es.common.ignored"]).to be_nil
    end
  end

  describe "plural forms" do
    # https://github.com/glebm/i18n-tasks/issues/600, https://github.com/glebm/i18n-tasks/issues/705
    in_test_app(
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en pl ru],
        ignore_missing: {"pl" => ["*.other", "ignored_group"]}
      }.to_yaml,
      "config/locales/en.yml" => {
        "en" => %w[cats dogs ignored_group untranslated].to_h { |key| [key, {"one" => "One", "other" => "Many"}] }
      }.to_yaml,
      "config/locales/pl.yml" => {
        "pl" => {
          "cats" => {"one" => "a", "few" => "b", "many" => "c"},
          "dogs" => {"one" => "a", "few" => "b"},
          "ignored_group" => {"one" => "a"}
        }
      }.to_yaml,
      "config/locales/ru.yml" => {
        "ru" => {
          "cats" => {"one" => "a", "few" => "b", "many" => "c"},
          "ignored_group" => {"one" => "a", "other" => "b"}
        }
      }.to_yaml
    )

    def missing_forms(locale)
      task.missing_locale_forest(locales: [locale], types: [:plural]).to_siblings.leaves
        .to_h { |leaf| [leaf.full_key(root: false), leaf.data[:missing_keys]] }
    end

    it "reports only the forms that are not ignored, and no ignored group" do
      expect(missing_forms("pl")).to eq("dogs" => [:many])
    end

    it "applies the ignores of a locale to that locale only" do
      expect(missing_forms("ru")).to match("cats" => [:other], "ignored_group" => contain_exactly(:few, :many))
    end

    # Pins behaviour that main already had
    it "still reports a group that is missing as a whole when one of its forms is ignored" do
      missing = task.missing_locale_forest(locales: ["pl"], types: [:diff]).to_siblings

      expect(missing.key_names(root: false)).to eq %w[untranslated.one untranslated.other]
    end
  end
end
