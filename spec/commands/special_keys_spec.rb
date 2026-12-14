# frozen_string_literal: true

require "spec_helper"

# Keys whose segments are blank or contain a dot are found as themselves, not as their parent or as nested keys.
RSpec.describe "Commands with blank and dotted key segments" do
  delegate :run_cmd, to: :TestCodebase

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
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
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  it "check-consistent-interpolations reports exactly the inconsistent keys" do
    expect(YAML.load(run_cmd("check-consistent-interpolations", "-fyaml")))
      .to eq("de" => {"blank" => {"" => "hallo %{objekt}"}, "a.b" => "punktiert"})
  end

  it "eq-base reports exactly the keys with the same value" do
    expect(YAML.load(run_cmd("eq-base", "-fyaml")))
      .to eq("de" => {"blank" => {"safe" => "OK %{name}"}, "same" => {"" => "Same"}})
  end

  describe "with empty mappings" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"section" => {"title" => "Hello %{name}"}, "empty" => {}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"section" => {}, "empty" => {}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "eq-base does not report them as equal values" do
      expect(YAML.load(run_cmd("eq-base", "-fyaml"))).to eq({})
    end

    it "check-consistent-interpolations does not report them" do
      expect(YAML.load(run_cmd("check-consistent-interpolations", "-fyaml"))).to eq({})
    end
  end
end
