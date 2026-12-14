# frozen_string_literal: true

require "spec_helper"

RSpec.describe "mv with an empty target, and missing warnings" do
  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A", "q" => {"r" => "R"}, "s" => "S"}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a" => "DE A", "s" => {"t" => "DE T"}}}.to_yaml,
      "app/models/x.rb" => "t('q'); t('a')"
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  def files
    %w[en de].to_h { |locale| [locale, File.read("config/locales/#{locale}.yml")] }
  end

  {
    "mv a ''" => ["mv", "a", ""],
    "cp a ''" => ["cp", "a", ""],
    "mv a '\\1', a group that is not there" => ["mv", "a", '\1'],
    "mv '(a|s)' '\\2'" => ["mv", "(a|s)", '\2']
  }.each do |description, args|
    it "#{description} fails before changing anything" do
      before = files
      expect { TestCodebase.run_cmd(*args) }.to raise_error(I18n::Tasks::CommandError, /empty/)
      expect(files).to eq(before)
    end
  end

  it "rm still removes keys" do
    TestCodebase.run_cmd("rm", "a")
    expect(YAML.load_file("config/locales/de.yml")).to eq("de" => {"s" => {"t" => "DE T"}})
  end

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
