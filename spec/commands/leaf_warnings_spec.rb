# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Warnings about a leaf that gets children" do
  in_test_app(
    "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
    "config/locales/en.yml" => {"en" => {"a" => "A", "q" => {"r" => "R"}, "s" => "S"}}.to_yaml,
    "config/locales/de.yml" => {"de" => {"a" => "DE A", "s" => {"t" => "DE T"}}}.to_yaml,
    "app/models/x.rb" => "t('q'); t('a')"
  )

  it "missing does not warn that a key missing as used gets the keys missing under it" do
    # de misses `q` as used, and `q.r` from the base locale: both are reported, `q` with its children
    err = TestCodebase.run_cmd_capture_stderr("missing")
    expect(err).not_to include("was a leaf")
  end

  it "still warns, with the locale, about a leaf and a scope in the data" do
    TestCodebase.setup("config/locales/de2.yml" => {"de" => {"s" => "DE S"}}.to_yaml,
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                  "data" => {"read" => ["config/locales/%{locale}2.yml", "config/locales/%{locale}.yml"]}}.to_yaml)
    err = TestCodebase.run_cmd_capture_stderr("data", "de")
    expect(err).to include("'de.s' was a leaf, now has children")
  end
end
