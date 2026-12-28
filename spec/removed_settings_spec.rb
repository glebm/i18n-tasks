# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Settings removed in 2.0" do
  let(:config) { {} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.merge(config).to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A"}}.to_yaml,
      "app/models/event.rb" => "I18n.t('a')\n"
    }
  end

  def search_config
    I18n::Tasks::BaseTask.new.search_config
  end

  {
    "search.scanner" => [{"search" => {"scanner" => "MyScanner"}}, /use `search\.scanners`/],
    "search.include" => [{"search" => {"include" => %w[*.rb]}}, /rename it to `search\.only`/],
    "search.ignore_lines" => [{"search" => {"ignore_lines" => %w[#]}}, /option of the pattern scanner/],
    "search.exclude_method_name_paths" => [{"search" => {"exclude_method_name_paths" => %w[app/x]}},
      /rename it to `search\.relative_exclude_method_name_paths`/],
    "relative_roots" => [{"relative_roots" => %w[app/cells]}, /move it under `search`/]
  }.each do |name, (removed, advice)|
    context "with #{name}" do
      let(:config) { removed }

      it "fails, saying what to do, instead of ignoring it" do
        expect { search_config }.to raise_error(I18n::Tasks::CommandError) { |error|
          expect(error.message).to match(/^- `#{Regexp.escape(name)}`: /).and match(advice).and include("UPGRADING.md")
        }
      end
    end
  end

  context "with several" do
    let(:config) { {"relative_roots" => %w[app/cells], "search" => {"include" => %w[*.rb], "scanner" => "MyScanner"}} }

    it "names them all" do
      expect { search_config }.to raise_error(I18n::Tasks::CommandError) { |error| expect(error.message.scan(/^- /).size).to eq 3 }
    end

    it "removes nothing" do
      before = File.read("config/locales/en.yml")
      expect { silence_stderr { TestCodebase.run_cli("remove-unused", "-y") } }.to raise_error(I18n::Tasks::CommandError)
      expect(File.read("config/locales/en.yml")).to eq before
    end
  end

  context "when they are left empty" do
    let(:config) { {"relative_roots" => [], "search" => {"include" => nil, "scanner" => ""}} }

    it "ignores them" do
      expect { search_config }.not_to raise_error
    end
  end
end
