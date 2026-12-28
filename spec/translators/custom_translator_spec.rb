# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/commands"

RSpec.describe "Custom translation backend" do
  delegate :run_cmd, :run_cmd_capture_stderr, to: :TestCodebase

  let(:calls) { [] }
  let(:base_values) { {"hi" => "Hi %{name}", "bye" => "Bye"} }
  let(:translation_config) { {"backend" => "MyTranslator"} }
  let(:translate) { ->(texts, **) { texts.map { |text| "T #{text}" } } }

  # A backend as a project writes it: a class that inherits nothing from i18n-tasks.
  let(:backend) do
    calls = self.calls
    translate = self.translate
    Class.new do
      define_method(:initialize) { |config| @config = config }
      define_method(:translate) do |texts, from:, to:, html:, keys:, **|
        calls << {texts: texts, from: from, to: to, html: html, keys: keys, config: @config}
        translate.call(texts)
      end
    end
  end

  in_test_app do
    {
      "config/i18n-tasks.yml" =>
        {"base_locale" => "en", "locales" => %w[en fr], "translation" => translation_config}.to_yaml,
      "config/locales/en.yml" => {"en" => base_values}.to_yaml,
      "config/locales/fr.yml" => {"fr" => {}}.to_yaml
    }
  end

  before { stub_const("MyTranslator", backend) }

  def translated
    YAML.load_file("config/locales/fr.yml")["fr"]
  end

  it "writes what the class returns" do
    run_cmd "translate-missing"

    expect(translated).to eq("hi" => "T Hi %{name}", "bye" => "T Bye")
  end

  context "with HTML, array and empty values" do
    let(:base_values) do
      {"a" => {"b_html" => "<b>Hi</b> %{name}"}, "list" => ["One", nil, "", "Two"], "n" => 1, "blank" => ""}
    end

    it "passes the unchanged texts with their keys, HTML apart from plain text" do
      run_cmd "translate-missing"

      expect(calls.map { |call| call.except(:config) }).to contain_exactly(
        {texts: ["<b>Hi</b> %{name}"], keys: ["a.b_html"], html: true, from: "en", to: "fr"},
        {texts: %w[One Two], keys: %w[list list], html: false, from: "en", to: "fr"}
      )
      expect(translated).to include("list" => ["T One", nil, "", "T Two"], "n" => 1, "blank" => "")
    end
  end

  context "with arrays of hashes" do
    let(:base_values) do
      {"faq" => [{"question" => "Q1", "answer" => "A1"}, {"question" => "Q2", "answer" => "A2"}]}
    end

    it "translates each text, and fills the progress bar exactly" do
      bar = nil
      allow(ProgressBar).to receive(:create).and_wrap_original { |create, **options| bar = create.call(**options) }

      run_cmd "translate-missing"

      expect(translated["faq"]).to eq(
        [{"question" => "T Q1", "answer" => "T A1"}, {"question" => "T Q2", "answer" => "T A2"}]
      )
      expect(bar).to have_attributes(progress: 4, total: 4)
    end
  end

  context "with only values that are not translated" do
    let(:base_values) { {"n" => 1, "blank" => ""} }

    it "copies them without calling the class" do
      run_cmd "translate-missing"

      expect(calls).to be_empty
      expect(translated).to eq("n" => 1, "blank" => "")
    end
  end

  context "with settings of its own" do
    let(:translation_config) { {"backend" => "MyTranslator", "my_model" => "large"} }

    it "passes the translation config to the class" do
      run_cmd "translate-missing"

      expect(calls.first[:config]).to include(my_model: "large")
    end
  end

  context "without an initialize method" do
    let(:backend) { Class.new { define_method(:translate) { |texts, **| texts.map { |text| "T #{text}" } } } }

    it "creates the class without the config" do
      run_cmd "translate-missing"

      expect(translated).to eq("hi" => "T Hi %{name}", "bye" => "T Bye")
    end
  end

  describe "batches" do
    let(:base_values) { (1..60).to_h { |i| ["k#{i}", "Text #{i}"] } }

    it "sends 50 texts at most by default" do
      run_cmd "translate-missing"

      expect(calls.map { |call| call[:texts].size }).to eq([50, 10])
      expect(translated.size).to eq(60)
    end

    it "uses the class's batch_size" do
      backend.define_method(:batch_size) { 25 }
      run_cmd "translate-missing"

      expect(calls.map { |call| call[:texts].size }).to eq([25, 25, 10])
    end
  end

  context "with a class that changes the texts it is given" do
    let(:translate) { ->(texts, **) { texts.map { |text| text.gsub!("%{name}", "<name>") || text } } }

    it "sends the original texts for every locale" do
      sent = []
      seen = translate
      backend.define_method(:translate) do |texts, **|
        sent << texts.map(&:dup)
        seen.call(texts)
      end
      File.write("config/i18n-tasks.yml",
        {"base_locale" => "en", "locales" => %w[en de fr], "translation" => translation_config}.to_yaml)
      run_cmd "translate-missing"

      expect(sent.map(&:sort)).to eq([["Bye", "Hi %{name}"]] * 2)
    end
  end

  context "with binary Strings, such as the body of a Net::HTTP response" do
    let(:translate) { ->(texts, **) { texts.map { |text| "é #{text}".b } } }

    it "writes them as UTF-8" do
      run_cmd "translate-missing"

      expect(translated).to eq("hi" => "é Hi %{name}", "bye" => "é Bye")
    end
  end

  describe "bad results" do
    {
      "values that are not Strings" => [->(texts, **) { texts.map { |text| {text: text} } }, /must return an Array of Strings/],
      "invalid UTF-8" => [->(texts, **) { texts.map { "\xE9".b } }, /not valid UTF-8/],
      "nil" => [->(_texts, **) {}, /must return an Array of Strings/],
      "too few translations" => [->(texts, **) { texts.drop(1) }, /Expected 2 translations, got 1/]
    }.each do |description, (result, message)|
      context "with #{description}" do
        let(:translate) { result }

        it "writes nothing and warns" do
          expect(run_cmd_capture_stderr("translate-missing")).to match(message)
          expect(translated).to be_blank
        end
      end
    end
  end

  describe "an invalid class name" do
    let(:translation_config) { {"backend" => "NoSuchTranslator"} }

    it "fails when the class is not loaded" do
      expect { run_cmd "translate-missing" }
        .to raise_error(I18n::Tasks::CommandError, /NoSuchTranslator is not a loaded class with a `translate` method/)
    end

    it "fails when the class has no translate method" do
      stub_const("NoSuchTranslator", Class.new)
      expect { run_cmd "translate-missing" }.to raise_error(I18n::Tasks::CommandError, /NoSuchTranslator is not/)
    end
  end
end
