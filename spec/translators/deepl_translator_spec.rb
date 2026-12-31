# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/commands"
require "deepl"

RSpec.describe "DeepL Translation" do
  nil_value_test = ["nil-value-key", nil, nil]
  text_test = ["key", "Hello, %{user} O'Neill! How are you?", "¡Hola, %{user} O'Neill! ¿Qué tal estás?"]
  html_test_plrl = ["html-key.html.one", "<span>Hello %{count}</span>", "<span>Hola %{count}</span>"]
  array_test = ["array-key", ["Hello.", nil, "", "Goodbye."], ["Hola.", nil, "", "Adiós."]]
  array_hash_test = ["array-hash-key",
    [{"hash_key1" => "How are you?"}, {"hash_key2" => nil}, {"hash_key3" => "Well."}],
    [{"hash_key1" => "¿Qué tal?"}, {"hash_key2" => nil}, {"hash_key3" => "Bien."}]]
  fixnum_test = ["numeric-key", 1, 1]
  ref_key_test = ["ref-key", :reference, :reference]
  # this test fails atm due to moving of the bold tag =>  "Hola, <b>%{user} </b> gran O'neill ❤︎ "
  # it could be a bug, but the api also allows to ignore certain tags and there is the new html-markup version which
  # could be used too
  html_test = ["html-key.html", "Hello, <b>%{user} big O'neill</b> ❤︎", "Hola, <b>%{user} gran O'neill</b> ❤︎"]
  support_test = ["support", "%{model} or similar", "%{model} o similar"]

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
        skip "temporarily disabled on JRuby due to https://github.com/jruby/jruby/issues/4802" if RUBY_ENGINE == "jruby"
        skip "DEEPL_AUTH_KEY env var not set" unless ENV["DEEPL_AUTH_KEY"]
        in_test_app_dir do
          task.data[:en] = build_tree("en" => {
            "common" => {
              "a" => "λ",
              "hello" => text_test[1],
              "hello_html" => html_test[1],
              "hello_plural_html" => {
                "one" => html_test_plrl[1]
              },
              "array_key" => array_test[1],
              "array_hash_key" => array_hash_test[1],
              "nil-value-key" => nil_value_test[1],
              "fixnum-key" => fixnum_test[1],
              "ref-key" => ref_key_test[1],
              "support" => support_test[1],
              "needs_escaping" => "Cars << Trucks / %{keep_this}",
              "needs_escaping_html" => "<span>Cars</span> << Trucks / %{keep_this}"
            }
          })
          task.data[:es] = build_tree("es" => {
            "common" => {
              "a" => "λ"
            }
          })

          run_cmd "translate-missing", "--backend=deepl"
          expect(task.t("common.hello", "es")).to eq(text_test[2])
          expect(task.t("common.hello_plural_html.one", "es")).to eq(html_test_plrl[2])
          expect(task.t("common.array_key", "es")).to eq(array_test[2])
          expect(task.t("common.nil-value-key", "es")).to eq(nil_value_test[2])
          expect(task.t("common.fixnum-key", "es")).to eq(fixnum_test[2])
          expect(task.t("common.ref-key", "es")).to eq(ref_key_test[2])
          expect(task.t("common.a", "es")).to eq("λ")
          expect(task.t("common.hello_html", "es")).to eq(html_test[2])
          expect(task.t("common.support", "es")).to eq(support_test[2])
          expect(task.t("common.needs_escaping", "es")).to eq("Coches << Camiones / %{keep_this}")
          # The << is automatically escaped when calling the translation service
          expect(
            task.t("common.needs_escaping_html", "es")
          ).to eq("<span>Coches</span> &lt;&lt; Camiones / %{keep_this}")
        end
      end
    end
  end

  describe "deepl-rb compatibility" do
    let(:client) { instance_double(DeepL::Client) }

    def build_translator(translation = {})
      task = I18n::Tasks::BaseTask.new(
        translation: {backend: "deepl", deepl_api_key: "dummy-key"}.merge(translation)
      )
      I18n::Tasks::Translators::DeeplTranslator.new(task)
    end

    def translate_forest(translator, values, to: "es", from: "en")
      forest = I18n::Tasks::Data::Tree::Siblings.from_nested_hash(to => values)
      translator.translate_forest(forest, from).to_hash
    end

    def texts_for(values)
      values.map { |value| DeepL::Resources::Text.new(value, "EN", nil) }
    end

    describe "with deepl-rb 4.x" do
      before do
        allow(DeepL::Client).to receive(:new).and_return(client)
      end

      it "constructs with a dummy API key" do
        expect { build_translator }.not_to raise_error
      end

      it "passes the configured host and timeout to DeepL::Client" do
        client_args = []
        allow(DeepL::Client).to receive(:new) do |*args, **options|
          client_args << [args, options]
          client
        end
        allow(client).to receive(:translate_text) { |values| texts_for(values) }

        translator = build_translator(deepl_host: "https://api-free.deepl.com")
        translate_forest(translator, {"hello" => "Hello"})

        expect(client_args).to eq([[["dummy-key"], {server_url: "https://api-free.deepl.com", timeout: 60}]])
      end

      it "leaves server_url out when no host is configured" do
        client_args = []
        allow(DeepL::Client).to receive(:new) do |*args, **options|
          client_args << [args, options]
          client
        end
        allow(client).to receive(:translate_text) { |values| texts_for(values) }

        translator = build_translator
        translate_forest(translator, {"hello" => "Hello"})

        expect(client_args).to eq([[["dummy-key"], {timeout: 60}]])
      end

      it "falls back to DEEPL_SERVER_URL when no host is configured" do
        ENV["DEEPL_SERVER_URL"] = "https://proxy.internal"
        client_args = []
        allow(DeepL::Client).to receive(:new) do |*args, **options|
          client_args << [args, options]
          client
        end
        allow(client).to receive(:translate_text) { |values| texts_for(values) }

        translator = build_translator
        translate_forest(translator, {"hello" => "Hello"})

        expect(client_args).to eq([[["dummy-key"], {server_url: "https://proxy.internal", timeout: 60}]])
      end

      it "prefers deepl_host over DEEPL_SERVER_URL" do
        ENV["DEEPL_SERVER_URL"] = "https://proxy.internal"
        client_args = []
        allow(DeepL::Client).to receive(:new) do |*args, **options|
          client_args << [args, options]
          client
        end
        allow(client).to receive(:translate_text) { |values| texts_for(values) }

        translator = build_translator(deepl_host: "https://api-free.deepl.com")
        translate_forest(translator, {"hello" => "Hello"})

        expect(client_args).to eq([[["dummy-key"], {server_url: "https://api-free.deepl.com", timeout: 60}]])
      end

      it "translates through DeepL::Client with client options and restores interpolations" do
        calls = []
        allow(client).to receive(:translate_text) do |values, source, target, **options|
          calls << [values, source, target, options]
          texts_for(["Hola, <i18n>%{user}</i18n>!"])
        end
        translator = build_translator

        result = translate_forest(translator, {"hello" => "Hello, %{user}!"})

        expect(result).to eq("es" => {"hello" => "Hola, %{user}!"})
        expect(calls).to eq([[["Hello, <i18n>%{user}</i18n>!"], "EN", "ES",
          {ignore_tags: ["i18n"], preserve_formatting: true, tag_handling: "xml"}]])
      end

      it "uses html options for html keys" do
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(["<b>Hola</b>"])
        end
        translator = build_translator

        result = translate_forest(translator, {"page" => {"title_html" => "<b>Hello</b>"}})

        expect(result).to eq("es" => {"page" => {"title_html" => "<b>Hola</b>"}})
        expect(calls).to eq([{ignore_tags: ["i18n"], tag_handling: "xml"}])
      end

      it "forwards deepl_options to DeepL::Client" do
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(values)
        end
        translator = build_translator(deepl_options: {formality: "prefer_less"})

        translate_forest(translator, {"hello" => "Hello"})

        expect(calls.first[:formality]).to eq("prefer_less")
      end

      it "maps deepl_options glossary_id to the client glossary option" do
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(values)
        end
        translator = build_translator(deepl_options: {glossary_id: "gid-option"})

        translate_forest(translator, {"hello" => "Hello"})

        expect(calls.first).to include(glossary: "gid-option")
        expect(calls.first).not_to have_key(:glossary_id)
      end

      it "maps a string glossary_id deepl_options key to the client glossary option" do
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(values)
        end
        translator = build_translator(deepl_options: {"glossary_id" => "gid-string"})

        translate_forest(translator, {"hello" => "Hello"})

        expect(calls.first).to include(glossary: "gid-string")
        expect(calls.first).not_to have_key(:glossary_id)
      end

      it "lets deepl_options glossary_id override the glossary from deepl_glossary_ids" do
        allow(client).to receive(:list_glossaries).and_return([
          double(id: "gid-list", ready: true, source_lang: "en", target_lang: "es")
        ])
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(values)
        end
        translator = build_translator(deepl_glossary_ids: %w[gid-list], deepl_options: {glossary_id: "gid-option"})

        translate_forest(translator, {"hello" => "Hello"})

        expect(calls.first).to include(glossary: "gid-option")
        expect(calls.first).not_to have_key(:glossary_id)
      end

      it "lets deepl-rb reject unknown deepl_options instead of dropping them" do
        allow(DeepL::Client).to receive(:new).and_call_original
        translator = build_translator(deepl_options: {unknown_option: true})
        translator.instance_variable_set(:@progress_bar, Struct.new(:progress).new(0))
        options = translator.send(:options_for_translate_values, from: "en", to: "es",
          **translator.send(:options_for_plain))

        expect do
          translator.send(:translate_values, ["Hello"], **options)
        end.to raise_error(ArgumentError, /unknown_option/)
      end

      it "uses ready glossaries from DeepL::Client#list_glossaries with the glossary option" do
        glossaries = [
          double(id: "gid-1", ready: false, source_lang: "en", target_lang: "es"),
          double(id: "gid-2", ready: true, source_lang: "en", target_lang: "es")
        ]
        allow(client).to receive(:list_glossaries).and_return(glossaries)
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(values.map(&:upcase))
        end
        translator = build_translator(deepl_glossary_ids: %w[gid-1 gid-2])

        result = translate_forest(translator, {"hello" => "Hello"})

        expect(result).to eq("es" => {"hello" => "HELLO"})
        expect(calls.first[:glossary]).to eq("gid-2")
      end

      it "selects the ready glossary matching the target language from several deepl_glossary_ids" do
        glossaries = [
          double(id: "gid-fr", ready: true, source_lang: "en", target_lang: "fr"),
          double(id: "gid-es", ready: true, source_lang: "en", target_lang: "es")
        ]
        allow(client).to receive(:list_glossaries).and_return(glossaries)
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(values)
        end
        translator = build_translator(deepl_glossary_ids: %w[gid-fr gid-es])

        translate_forest(translator, {"hello" => "Hello"})

        expect(calls.first[:glossary]).to eq("gid-es")
      end

      it "falls back to the first configured glossary id when no glossary is listed" do
        allow(client).to receive(:list_glossaries).and_return([])
        calls = []
        allow(client).to receive(:translate_text) do |values, _source, _target, **options|
          calls << options
          texts_for(values)
        end
        translator = build_translator(deepl_glossary_ids: %w[gid-1 gid-2])

        translate_forest(translator, {"hello" => "Hello"})

        expect(calls.first[:glossary]).to eq("gid-1")
      end

      it "maps aliased target locales" do
        calls = []
        allow(client).to receive(:translate_text) do |values, source, target, **options|
          calls << [values, source, target, options]
          texts_for(values)
        end
        translator = build_translator(deepl_locale_aliases: {"pt" => "pt-br"})

        result = translate_forest(translator, {"hello" => "Hello"}, to: "pt")

        expect(result).to eq("pt" => {"hello" => "Hello"})
        expect(calls.first[1, 2]).to eq(["EN", "PT-BR"])
      end
    end

    it "fails before sending anything when a target locale needs a variant" do
      allow(DeepL::Client).to receive(:new).and_return(client)
      forest = I18n::Tasks::Data::Tree::Siblings.from_nested_hash("es" => {"a" => "A"}, "pt" => {"a" => "A"})

      # `client` is a double that takes no calls
      expect { build_translator.translate_forest(forest, "en") }
        .to raise_error(I18n::Tasks::CommandError, /specific variant to translate to pt\. .*deepl_locale_aliases/)
    end

    it "fails without an API key" do
      expect { build_translator(deepl_api_key: "") }.to raise_error(I18n::Tasks::CommandError, /DEEPL_AUTH_KEY/)
    end

    describe "with deepl-rb 3.x" do
      it "fails, asking to upgrade, without DeepL::Client" do
        hide_const("DeepL::Client")
        expect { build_translator }.to raise_error(I18n::Tasks::CommandError, /needs `deepl-rb` 4\.0 or later/)
      end

      it "fails with the DeepL::Client of 3.10, which has no list_glossaries" do
        stub_const("DeepL::Client", Class.new)
        expect { build_translator }.to raise_error(I18n::Tasks::CommandError, /needs `deepl-rb` 4\.0 or later/)
      end
    end
  end
end
