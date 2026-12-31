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
    "search.prism" => [{"search" => {"prism" => "ruby"}}, /rename it to `search\.mode`/],
    "search.ast_matchers" => [{"search" => {"ast_matchers" => %w[MyMatcher]}}, /Port your own matchers to `search\.extensions`/],
    "search.receiver_messages" => [{"search" => {"receiver_messages" => [[nil, "it"]]}}, /use an extension/],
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

  context "with prism: false" do
    let(:config) { {"search" => {"prism" => false}} }

    it "fails, as the scanner it asked for is gone" do
      expect { search_config }.to raise_error(I18n::Tasks::CommandError, /`search\.prism`/)
    end
  end

  context "with prism set for a scanner" do
    let(:config) { {"search" => {"scanners" => [["::I18n::Tasks::Scanners::RubyScanner", {"prism" => "ruby"}]]}} }

    it "fails" do
      expect { search_config }.to raise_error(I18n::Tasks::CommandError, /`search\.prism`/)
    end
  end

  context "with RubyAstScanner in scanners" do
    let(:config) { {"search" => {"scanners" => [["::I18n::Tasks::Scanners::RubyAstScanner", {"only" => %w[*.rb]}]]}} }

    it "fails, naming the scanner to use" do
      expect { search_config }.to raise_error(I18n::Tasks::CommandError, /RubyAstScanner` in `search\.scanners`: use .*RubyScanner/)
    end
  end

  # An option of the pattern scanner, not the removed setting
  context "with ignore_lines set for a scanner" do
    let(:config) { {"search" => {"scanners" => [["::I18n::Tasks::Scanners::PatternWithScopeScanner", {"ignore_lines" => {}}]]}} }

    it "does not fail" do
      expect { search_config }.not_to raise_error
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
    let(:config) { {"relative_roots" => [], "search" => {"include" => nil, "scanner" => "", "prism" => nil, "ast_matchers" => []}} }

    it "ignores them" do
      expect { search_config }.not_to raise_error
    end
  end

  it "the gem includes UPGRADING.md, which the errors link to" do
    gemspec = Dir.chdir(I18n::Tasks.gem_path) { Gem::Specification.load("i18n-tasks.gemspec") }
    expect(gemspec.files).to include("UPGRADING.md")
  end

  describe "relative_roots with a folder that Prism has no rule for" do
    let(:roots) { %w[app/views engine/app/helpers/ app/cells] }

    context "without search.mode" do
      let(:config) { {"search" => {"relative_roots" => roots}} }

      it "fails, as keys used there could look unused" do
        expect { search_config }.to raise_error(I18n::Tasks::CommandError, /`search\.relative_roots` \(app\/cells\).*set `mode: "rails"`/)
      end
    end

    [{"mode" => "rails"}, {"scanners" => [["::I18n::Tasks::Scanners::RubyScanner", {"mode" => "ruby"}]]}].each do |mode|
      context "with #{mode}" do
        let(:config) { {"search" => {"relative_roots" => roots}.merge(mode)} }

        it "does not fail" do
          expect { search_config }.not_to raise_error
        end
      end
    end

    # Both without `mode`: Prism does not read either
    {
      "relative_roots set for the Ruby scanner" =>
        [{"scanners" => [["::I18n::Tasks::Scanners::RubyScanner", {"relative_roots" => %w[app/cells]}]]}, /relative_roots` \(app\/cells\)/],
      "mode set for another scanner only" =>
        [{"relative_roots" => %w[app/cells], "scanners" => [["::I18n::Tasks::Scanners::RubyScanner", {"mode" => "rails"}],
          ["::I18n::Tasks::Scanners::ErbAstScanner"]]}, /relative_roots` \(app\/cells\)/],
      "relative_exclude_method_name_paths" =>
        [{"relative_exclude_method_name_paths" => %w[app/presenters]}, /relative_exclude_method_name_paths` \(app\/presenters\)/]
    }.each do |name, (search, message)|
      context "with #{name}" do
        let(:config) { {"search" => search} }

        it "fails" do
          expect { search_config }.to raise_error(I18n::Tasks::CommandError, message)
        end
      end
    end

    context "with the pattern scanner only, which reads them" do
      let(:config) { {"search" => {"relative_roots" => roots, "scanners" => [["::I18n::Tasks::Scanners::PatternWithScopeScanner"]]}} }

      it "does not fail" do
        expect { search_config }.not_to raise_error
      end
    end

    context "with the default folders only" do
      let(:config) { {"search" => {"relative_roots" => %w[app/views engine/app/helpers/]}} }

      it "does not fail" do
        expect { search_config }.not_to raise_error
      end
    end
  end

  it "fails on add_ast_matcher in the config, saying what to do" do
    File.write("config/i18n-tasks.yml", "# <% I18n::Tasks.add_ast_matcher('MyMatcher') %>\nbase_locale: en\n")
    expect { I18n::Tasks::BaseTask.new }.to raise_error(I18n::Tasks::CommandError, /add_ast_matcher was removed.*Port MyMatcher/)
  end
end
