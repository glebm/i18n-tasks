# frozen_string_literal: true

require "spec_helper"

# Ruby and ERB files are read with Prism since 2.0, also when a config from 1.x does not say so. `remove-unused` waits for
# `search.mode`, which the upgrade steps say to set after comparing the reports.
RSpec.describe "remove-unused without search.mode" do
  let(:search) { {} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => search}.to_yaml,
      "config/locales/en.yml" => {"en" => {"used" => "U", "unused" => "X"}}.to_yaml,
      "app/models/a.rb" => %(t("used")\n)
    }
  end

  def remove_unused = TestCodebase.run_cmd("remove-unused", "-y")

  def keys = YAML.load_file("config/locales/en.yml")["en"].keys

  ruby_scanner = "::I18n::Tasks::Scanners::RubyScanner"
  erb_scanner = "::I18n::Tasks::Scanners::ErbAstScanner"
  pattern_scanner = "::I18n::Tasks::Scanners::PatternWithScopeScanner"

  {
    "no search settings" => {},
    "mode set for one of the scanners that use Prism" => {"scanners" => [[ruby_scanner, {"mode" => "rails"}], [erb_scanner]]}
  }.each do |name, settings|
    context "with #{name}" do
      let(:search) { settings }

      it "fails and removes nothing" do
        expect { remove_unused }.to raise_error(I18n::Tasks::CommandError, /remove-unused needs `search\.mode`.*UPGRADING\.md.*mode: "ruby"/)
        expect(keys).to eq %w[used unused]
      end
    end
  end

  context "with mode: false, as a renamed prism: false" do
    let(:search) { {"mode" => false} }

    it "fails and removes nothing" do
      expect { remove_unused }.to raise_error(I18n::Tasks::CommandError, /search\.mode must be "rails" or "ruby", not "false"/)
      expect(keys).to eq %w[used unused]
    end
  end

  it "does not stop unused" do
    expect(TestCodebase.run_cmd("unused", "-fkeys")).to include("en.unused")
  end

  {
    "mode" => {"mode" => "ruby"},
    "mode set for the only scanner that uses Prism" => {"scanners" => [[ruby_scanner, {"mode" => "rails"}], [pattern_scanner]]},
    "only a scanner that does not use Prism" => {"scanners" => [[pattern_scanner]]}
  }.each do |name, settings|
    context "with #{name}" do
      let(:search) { settings }

      it "removes the unused keys" do
        remove_unused
        expect(keys).to eq %w[used]
      end
    end
  end
end
