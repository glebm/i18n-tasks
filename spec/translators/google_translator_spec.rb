# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/commands"

RSpec.describe "Google Translation" do
  nil_value_test = ["nil-value-key", nil, nil]
  empty_value_test = ["empty-value-key", "", ""]
  text_test = ["hello", "Hello, %{user} O'Neill!", "¡Hola, %{user} O'Neill!"]
  text_test_multiline = [
    "hello_multiline",
    "Hello,\n%{user}\nO'Neill",
    "Hola,\n%{user}\nO'Neill"
  ]
  html_test = ["html-key.html", "Hello, <b>%{user} O'Neill</b>", "Hola, <b>%{user} O'Neill</b>"]
  html_test_plrl = ["html-key.html.one", "<b>Hello %{count}</b>", "<b>Hola %{count}</b>"]
  html_test_multiline = [
    "html-key.html.multiline_html",
    "<b>Hello</b>\n<b>%{user}</b>",
    "<b>Hola</b>\n <b>%{user}</b>"
  ]
  # Google Translate API adds extra spaces before some characters
  # https://issuetracker.google.com/issues/119256504?pli=1
  # Atleast it should be valid HTML
  html_test_multiline_indentation = [
    "html-key.html.multiline_indentation_html",
    "<p>Hello</p>\n<ul>\n  <li>%{user}</li>\n  <li>\n    %{user2}\n  </li>\n  <li>Dog</li>\n<ul>\n",
    "<p>Hola</p>\n<ul>\n  <li> %{user}</li>\n  <li>\n     %{user2}\n  </li>\n  <li> Perro</li>\n<ul>\n"
  ]
  array_test = ["array-key", ["Hello.", nil, "", "Goodbye."], ["Hola.", nil, "", "Adiós."]]
  fixnum_test = ["numeric-key", 1, 1]
  ref_key_test = ["ref-key", :reference, :reference]

  describe "real world test" do
    delegate :i18n_task, :in_test_app_dir, :run_cmd, to: :TestCodebase

    before do
      TestCodebase.setup("config/locales/en.yml" => "", "config/locales/es.yml" => "")
    end

    after do
      TestCodebase.teardown
    end

    context "with default" do
      let(:task) { i18n_task }

      it "translate-missing", :real_api do
        skip "GOOGLE_TRANSLATE_API_KEY env var not set" unless ENV["GOOGLE_TRANSLATE_API_KEY"]
        skip "GOOGLE_TRANSLATE_API_KEY env var is empty" if ENV["GOOGLE_TRANSLATE_API_KEY"].empty?
        in_test_app_dir do
          task.data[:en] = build_tree(
            "en" => {
              "common" => {
                "a" => "λ",
                "hello" => text_test[1],
                "hello_multiline" => text_test_multiline[1],
                "hello_html" => html_test[1],
                "hello_plural_html" => {
                  "one" => html_test_plrl[1]
                },
                "hello_multiline_html" => html_test_multiline[1],
                "multiline_indentation_html" => html_test_multiline_indentation[1],
                "array_key" => array_test[1],
                "nil-value-key" => nil_value_test[1],
                "empty-value-key" => empty_value_test[1],
                "fixnum-key" => fixnum_test[1],
                "ref-key" => ref_key_test[1]
              }
            }
          )
          task.data[:es] = build_tree("es" => {
            "common" => {
              "a" => "λ"
            }
          })

          run_cmd "translate-missing"
          expect(task.t("common.hello", "es")).to eq(text_test[2])
          expect(task.t("common.hello_multiline", "es")).to eq(text_test_multiline[2])
          expect(task.t("common.hello_html", "es")).to eq(html_test[2])
          expect(task.t("common.hello_plural_html.one", "es")).to eq(html_test_plrl[2])
          expect(task.t("common.hello_multiline_html", "es")).to eq(html_test_multiline[2])
          expect(task.t("common.multiline_indentation_html", "es")).to eq(html_test_multiline_indentation[2])
          expect(task.t("common.array_key", "es")).to eq(array_test[2])
          expect(task.t("common.nil-value-key", "es")).to eq(nil_value_test[2])
          expect(task.t("common.empty-value-key", "es")).to eq(empty_value_test[2])
          expect(task.t("common.fixnum-key", "es")).to eq(fixnum_test[2])
          expect(task.t("common.ref-key", "es")).to eq(ref_key_test[2])
          expect(task.t("common.a", "es")).to eq("λ")
        end
      end
    end
  end

  describe "chinese simplified vs traditional" do
    delegate :i18n_task, :in_test_app_dir, :run_cmd, to: :TestCodebase

    before do
      TestCodebase.setup(
        "config/locales/en.yml" => "",
        "config/locales/zh.yml" => "",
        "config/locales/zh-cn.yml" => "",
        "config/locales/zh-hans.yml" => "",
        "config/locales/zh-tw.yml" => "",
        "config/locales/zh-hant.yml" => "",
        "config/locales/zh-hk.yml" => "",
        "config/locales/es.yml" => ""
      )
    end

    after do
      TestCodebase.teardown
    end

    context "when translate-missing" do
      let(:task) { i18n_task }

      it "allows google to decide proper language from locale", :real_api do
        skip "GOOGLE_TRANSLATE_API_KEY env var not set" unless ENV["GOOGLE_TRANSLATE_API_KEY"]
        skip "GOOGLE_TRANSLATE_API_KEY env var is empty" if ENV["GOOGLE_TRANSLATE_API_KEY"].empty?
        in_test_app_dir do
          task.data[:en] = build_tree("en" => {"common" => {"a" => "λ", "horse" => "horse"}})

          # Loading translations seems to require at least one existing value.
          %w[zh zh-cn zh-hans zh-tw zh-hant zh-hk].each do |locale|
            task.data[locale] = build_tree(locale => {"common" => {"a" => "λ"}})
          end

          run_cmd "translate-missing"

          expect(task.t("common.horse", "zh")).to eq("马") # Simplified Chinese
          expect(task.t("common.horse", "zh-cn")).to eq("马") # Simplified Chinese
          expect(task.t("common.horse", "zh-hans")).to eq("马") # Simplified Chinese
          expect(task.t("common.horse", "zh-tw")).to eq("馬") # Traditional Chinese
          expect(task.t("common.horse", "zh-hant")).to eq("馬") # Traditional Chinese
          expect(task.t("common.horse", "zh-hk")).to eq("馬") # Traditional Chinese
        end
      end
    end
  end

  describe "API key" do
    delegate :run_cmd_capture_stderr, to: :TestCodebase

    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en", "locales" => %w[en es], "translation" => {"api_key" => "deprecated-key"}
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {"hello" => "Hello"}}.to_yaml,
      "config/locales/es.yml" => {"es" => {}}.to_yaml
    )

    let(:request_paths) { [] }

    before do
      response = Net::HTTPOK.new("1.1", "200", "OK")
      allow(response).to receive(:body).and_return({data: {translations: [{translatedText: "Hola"}]}}.to_json)
      http = instance_double(Net::HTTP)
      allow(http).to receive(:request) do |request|
        request_paths << request.path
        response
      end
      allow(Net::HTTP).to receive(:start).and_yield(http)
    end

    it "translates with the deprecated translation.api_key, and warns" do
      err = run_cmd_capture_stderr("translate-missing", "--backend", "google")

      expect(err).to include("[DEPRECATED] Please rename Google Translate API Key from `api_key` to " \
                             "`google_translate_api_key`.")
      expect(request_paths).to eq ["/language/translate/v2?key=deprecated-key"]
      expect(YAML.load_file("config/locales/es.yml")).to eq("es" => {"hello" => "Hola"})
    end

    # Only pins current behaviour
    it "prefers google_translate_api_key over the deprecated translation.api_key" do
      File.write("config/i18n-tasks.yml", {
        "base_locale" => "en", "locales" => %w[en es],
        "translation" => {"api_key" => "deprecated-key", "google_translate_api_key" => "current-key"}
      }.to_yaml)
      run_cmd_capture_stderr("translate-missing", "--backend", "google")

      expect(request_paths).to eq ["/language/translate/v2?key=current-key"]
    end
  end
end
