# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Missing plural forms, by the keys of the base locale and the rule of the locale" do
  let(:task) { I18n::Tasks::BaseTask.new }

  let(:base_keys) do
    {
      status: {other: "Other", open: "Open"},
      versions: {"1": "First"},
      explicit: {"1": "A cat", other: "%{count} cats"},
      cats: {one: "%{count} cat", other: "%{count} cats"}
    }
  end

  in_test_app do
    {
      "config/i18n-tasks.yml" => {base_locale: "en", locales: %w[en pl sv]}.to_yaml,
      "config/locales/en.yml" => {en: base_keys}.to_yaml,
      "config/locales/pl.yml" => {pl: {
        status: {other: "Inne", open: "Otwarte"},
        versions: {"1": "Pierwsza"},
        explicit: {one: "a", few: "b", many: "c"},
        cats: {one: "a", few: "b"}
      }}.to_yaml,
      "config/locales/sv.yml" => {sv: {
        status: {other: "Annat"},
        versions: {"1": "Första"},
        explicit: {"1": "En katt"},
        cats: {one: "a", other: "b"},
        extra: {other: "x"}
      }}.to_yaml
    }
  end

  # @return [Hash{String => Array<Symbol>}] the missing forms by key
  def missing_forms(**options)
    task.missing_locale_forest(types: %i[plural], **options).to_siblings.leaves.to_h do |leaf|
      [leaf.full_key, leaf.data[:missing_keys]]
    end
  end

  it "reports only plural groups, and only the forms they need" do
    expect(missing_forms).to eq(
      "pl.cats" => %i[many],
      "sv.explicit" => %i[other],
      "sv.extra" => %i[one]
    )
  end

  # Passes without the check of the base locale's keys too: guards that it reads the given base locale
  it "reads the given base locale's keys" do
    expect(missing_forms(base_locale: "sv")).to include("sv.status" => %i[one])
  end

  it "`missing` prints a key that is not a plural form on its own" do
    File.write("config/locales/sv.yml", {sv: {status: {open: "Öppen"}}}.to_yaml)
    expect(TestCodebase.run_cmd("missing", "-l", "sv", "-t", "diff")).to include("status.other")
  end

  it "a key of another locale is not hidden by other keys of the base locale" do
    File.write("config/locales/en.yml", {en: base_keys.merge(status: {open: "Open"})}.to_yaml)
    expect(task.missing_diff_keys("en", "sv").key_names(root: true)).to include("status.other")
  end
end
