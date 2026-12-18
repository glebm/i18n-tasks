# frozen_string_literal: true

require "spec_helper"

RSpec.describe "mv and cp with an empty target key" do
  in_test_app(
    "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
    "config/locales/en.yml" => {"en" => {"a" => "A", "q" => {"r" => "R"}, "s" => "S"}}.to_yaml,
    "config/locales/de.yml" => {"de" => {"a" => "DE A", "s" => {"t" => "DE T"}}}.to_yaml,
    "app/models/x.rb" => "t('q'); t('a')"
  )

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
end
