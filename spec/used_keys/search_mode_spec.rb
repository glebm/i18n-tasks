# frozen_string_literal: true

require "spec_helper"

RSpec.describe "search.mode" do
  let(:search) { {} }
  # human_attribute_name is only found in the rails mode
  let(:rails_key) { "activerecord.attributes.event.title" }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => search}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A"}}.to_yaml,
      "app/models/event.rb" => "class Event\n  def title = [t('a'), Event.human_attribute_name(:title)]\nend\n",
      "app/views/index.html.erb" => "<%= Event.human_attribute_name(:title) %>"
    }
  end

  def used_keys
    I18n::Tasks::BaseTask.new.used_key_tree.key_names(root: true)
  end

  [{}, {"mode" => nil}, {"mode" => "rails"}].each do |config|
    context "with #{config}" do
      let(:search) { config }

      it "scans in the rails mode" do
        expect(used_keys).to contain_exactly("a", rails_key)
      end
    end
  end

  context "with mode: ruby" do
    let(:search) { {"mode" => "ruby"} }

    it "scans Ruby only" do
      expect(used_keys).to contain_exactly("a")
    end
  end

  context "with an unknown mode" do
    let(:search) { {"mode" => "Rails"} }

    it "fails, naming the modes" do
      expect { used_keys }.to raise_error(I18n::Tasks::CommandError, 'search.mode must be "rails" or "ruby", not "Rails"')
    end
  end

  it "prints no warning with the config template" do
    task = I18n::Tasks::BaseTask.new(config_file: File.join(I18n::Tasks.gem_path, "templates/config/i18n-tasks.yml"))
    expect(capture_stderr { task.used_key_tree }).to be_empty
  end

  it "runs without the parser gem" do
    # The load path of this process: after `Bundler.with_original_env` in threads, ENV may no longer load the bundle.
    load_path = $LOAD_PATH.flat_map { |path| ["-I", path.to_s] }
    script = 'require "i18n/tasks/cli"; I18n::Tasks::BaseTask.new.used_key_tree; print $LOADED_FEATURES.grep(%r{/lib/(parser|ast)\.rb}).size'
    expect(IO.popen([RbConfig.ruby, *load_path, "-e", script], &:read)).to eq "0"
  end
end
