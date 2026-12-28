# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Deprecations of the whitequark/parser scanner" do
  include CaptureStd

  let(:search) { {} }
  let(:source) { "class Event\n  def title = t('event.title')\nend\n" }
  let(:parser_warning) { "[DEPRECATED] i18n-tasks 2.0 will scan Ruby and ERB files with Prism only" }
  let(:built_in_matchers) do
    %w[I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher ::I18n::Tasks::Scanners::AstMatchers::DefaultI18nSubjectMatcher]
  end

  in_test_app do
    {
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => search.deep_stringify_keys}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A"}}.to_yaml,
      "app/models/event.rb" => source,
      "app/views/index.html.erb" => "<%= t('view.title') %>",
      "app/views/index.html.slim" => "= t 'slim.title'"
    }
  end

  around do |example|
    # Other specs add matchers to the defaults
    matchers = I18n::Tasks::Configuration::DEFAULTS[:search][:ast_matchers]
    saved = matchers.dup
    matchers.clear
    example.call
  ensure
    matchers.replace(saved)
  end

  before { I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.clear }

  # Scans twice, with two tasks
  def scan
    keys = nil
    err = capture_stderr { 2.times { keys = I18n::Tasks::BaseTask.new.used_key_tree.key_names(root: true) } }
    [keys, err]
  end

  it "warns once without search.mode, and finds the same keys" do
    keys, err = scan
    expect(keys).to match_array(%w[event.title view.title slim.title])
    expect(err.scan("[DEPRECATED]").size).to eq 1
    expect(err).to include(parser_warning, "blob/main/UPGRADING.md", 'mode: "rails"')
  end

  it "keeps the warning out of stdout" do
    out = nil
    err = capture_stderr { out = capture_stdout { TestCodebase.run_cli("missing", "-fyaml") } }
    expect(err).to include(parser_warning)
    expect(YAML.safe_load(out).fetch("en").keys).to match_array(%w[event view slim])
  end

  it "does not warn in commands that do not scan the source" do
    expect(capture_stderr { TestCodebase.run_cli("normalize") }).not_to include("[DEPRECATED]")
  end

  it "check-prism does not print the warning whose steps run it" do
    expect(capture_stderr { TestCodebase.run_cli("check-prism") }).not_to include("[DEPRECATED]")
  end

  it "check-prism uses the rails mode in a Rails app without the rails gem" do
    FileUtils.touch("config/application.rb")
    silence_stderr { TestCodebase.run_cli("check-prism") }
    expect(File.read("tmp/i18n_tasks_check_prism.md")).to include("Prism mode: rails")
  end

  %w[rails ruby].each do |mode|
    context "with mode: #{mode}" do
      let(:search) { {mode: mode, relative_roots: %w[app/cells]} }

      it "does not warn: relative_roots is still for the regexp scanner" do
        expect(scan.last).to be_empty
      end
    end
  end

  context "when no Ruby or ERB file is scanned" do
    let(:search) { {exclude: %w[*.rb *.erb], relative_roots: %w[app/cells]} }

    it "does not warn" do
      expect(scan.last).to be_empty
    end
  end

  context "with the built-in ast_matchers" do
    let(:search) { {ast_matchers: built_in_matchers} }

    it "says that mode: rails replaces them" do
      err = scan.last
      expect(err.scan("[DEPRECATED] `search.ast_matchers` will be removed in i18n-tasks 2.0. `mode: \"rails\"` finds").size).to eq 1
      expect(err).to include(parser_warning)
    end
  end

  context "with ast_matchers that Prism does not read" do
    let(:search) { {mode: "rails", ast_matchers: built_in_matchers + %w[MyMatcher]} }

    it "points to Prism extensions, naming only the project's own matchers" do
      err = scan.last
      expect(err.scan("[DEPRECATED]").size).to eq 1
      expect(err).to include("`search.extensions` instead of MyMatcher. See https://")
    end
  end

  it "warns about matchers added with add_ast_matcher" do
    I18n::Tasks.add_ast_matcher(built_in_matchers.first)
    expect(scan.last).to include("`search.ast_matchers` will be removed")
  end

  context "with receiver_messages" do
    let(:search) { {mode: "ruby", receiver_messages: [[nil, "it"]]} }

    it "points to Prism extensions" do
      expect(scan.last).to include("`search.receiver_messages` will be removed in i18n-tasks 2.0. " \
                                   "Use a Prism extension in `search.extensions` instead. See https://")
    end
  end

  context "with relative_roots that add folders to the default" do
    let(:search) { {relative_roots: %w[app/views app/cells]} }

    it "warns once, naming those folders" do
      err = scan.last
      expect(err.scan("will not use `search.relative_roots` (app/cells) for Ruby and ERB files").size).to eq 1
    end
  end

  context "with relative_roots that add many folders" do
    let(:search) { {relative_roots: %w[a b c d].map { |engine| "#{engine}/app/cells" }} }

    it "names the first three" do
      expect(scan.last).to include("(a/app/cells, b/app/cells, c/app/cells, …)")
    end
  end

  context "with relative_roots from the default, also in an engine" do
    let(:search) { {relative_roots: %w[app/views app/controllers engine/app/views]} }

    it "does not warn about them" do
      expect(scan.last).not_to include("relative_roots")
    end
  end

  # human_attribute_name is only found in the rails mode
  describe "search.prism" do
    let(:source) { "class Event\n  def title = Event.human_attribute_name(:title)\nend\n" }
    let(:rails_key) { "activerecord.attributes.event.title" }

    {"rails" => "rails", "ruby" => "ruby", true => "rails"}.each do |prism, mode|
      context "when #{prism.inspect}" do
        let(:search) { {prism: prism} }

        it "warns once, naming mode: #{mode}, and scans in that mode" do
          keys, err = scan
          expect(err.scan("[DEPRECATED]").size).to eq 1
          expect(err).to include("`search.prism` will be removed in i18n-tasks 2.0. Use `mode: \"#{mode}\"` instead.")
          expect(keys.include?(rails_key)).to be(mode == "rails")
        end
      end
    end

    context "with mode" do
      let(:search) { {prism: "rails", mode: "ruby"} }

      it "warns, and mode wins" do
        keys, err = scan
        expect(err).to include("`search.prism` will be removed")
        expect(keys).not_to include(rails_key)
      end
    end

    context "when set for a scanner" do
      let(:search) { {scanners: [["::I18n::Tasks::Scanners::RubyScanner", {only: %w[*.rb], prism: "rails"}]]} }

      it "warns, and scans with Prism" do
        keys, err = scan
        expect(err.scan("[DEPRECATED]").size).to eq 1
        expect(err).to include("`search.prism` will be removed")
        expect(keys).to eq [rails_key]
      end
    end
  end

  context "with an unknown mode" do
    let(:search) { {mode: "Rails"} }

    it "fails, naming the modes" do
      expect { scan }.to raise_error(I18n::Tasks::CommandError, 'search.mode must be "rails" or "ruby", not "Rails"')
    end
  end

  context "with an i18n-tasks-skip-prism comment" do
    let(:search) { {mode: "rails"} }
    let(:source) { "# i18n-tasks-skip-prism\nt('event.title')\n" }

    it "warns once, naming the file, and still finds its keys" do
      keys, err = scan
      expect(keys).to include("event.title")
      expect(err.scan("[DEPRECATED]").size).to eq 1
      expect(err).to include("`i18n-tasks-skip-prism` comments, as in app/models/event.rb")
    end
  end

  it "the config template uses Prism" do
    template = File.join(I18n::Tasks.gem_path, "templates/config/i18n-tasks.yml")
    task = I18n::Tasks::BaseTask.new(config_file: template)
    expect(task.search_config[:mode]).to eq "rails"
    expect(capture_stderr { task.used_key_tree }).to be_empty
  end

  it "the gem includes UPGRADING.md, which the warnings link to" do
    gemspec = Dir.chdir(I18n::Tasks.gem_path) { Gem::Specification.load("i18n-tasks.gemspec") }
    expect(gemspec.files).to include("UPGRADING.md")
  end
end
