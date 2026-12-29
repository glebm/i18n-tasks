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

    before { I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.clear }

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

    def glossary(id, created, source: "en", target: "es", ready: true)
      DeepL::Resources::Glossary.new({
        "glossary_id" => id, "creation_time" => created, "ready" => ready,
        "source_lang" => source, "target_lang" => target
      }, nil, nil)
    end

    describe "with deepl-rb 4.x" do
      before do
        allow(DeepL::Client).to receive(:new).and_return(client)
      end

      it "constructs with a dummy API key" do
        expect { build_translator }.not_to raise_error
      end

      it "warns once when deepl_version is set with deepl-rb 4.x" do
        err = capture_stderr do
          build_translator(deepl_version: "v2")
          build_translator(deepl_version: "v2")
        end

        expect(err.scan("[DEPRECATED]").size).to eq(1)
        expect(err).to include("`deepl_version` is deprecated")
        expect(err).to include("no effect with `deepl-rb` 4.x")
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

      describe "deepl_use_most_recent_glossary" do
        let(:calls) { [] }
        let(:glossaries) do
          [
            glossary("older", "2026-01-02T04:00:00+02:00"),
            glossary("newest", "2026-01-02T02:00:00.123Z", target: "ES"),
            glossary("pending", "2026-01-04T00:00:00Z", ready: false),
            glossary("wrong-source", "2026-01-05T00:00:00Z", source: "fr"),
            glossary("portuguese", "2026-01-06T00:00:00Z", target: "pt")
          ]
        end

        before do
          allow(client).to receive(:list_glossaries).and_return(glossaries)
          allow(client).to receive(:translate_text) do |values, _source, _target, **options|
            calls << options
            texts_for(values)
          end
        end

        it "compares creation times only among ready matches and reuses the list across languages" do
          translator = build_translator(deepl_use_most_recent_glossary: true, deepl_locale_aliases: {"pt" => "pt-br"})
          expect(client).to receive(:list_glossaries).once.and_return(glossaries)

          translate_forest(translator, {"hello" => "Hello"}, from: "en-US")
          translate_forest(translator, {"hello" => "Hello"}, to: "pt")

          expect(calls.map { |opts| opts[:glossary] }).to eq(%w[newest portuguese])
        end

        it "ignores the configured list and its fallback when selecting automatically" do
          translator = build_translator(deepl_use_most_recent_glossary: true, deepl_glossary_ids: ["older"])

          translate_forest(translator, {"hello" => "Hello"})
          translate_forest(translator, {"hello" => "Hello"}, to: "de")

          expect(calls.first[:glossary]).to eq("newest")
          expect(calls.last).not_to have_key(:glossary)
        end

        it "skips entries without a usable creation time" do
          glossaries.unshift(glossary("missing", nil), glossary("invalid", "unknown"))
          translator = build_translator(deepl_use_most_recent_glossary: true)

          translate_forest(translator, {"hello" => "Hello"})

          expect(calls.first[:glossary]).to eq("newest")
        end

        it "omits the glossary when no matching entry has a creation time" do
          glossaries.replace([glossary("undated", nil)])
          translator = build_translator(deepl_use_most_recent_glossary: true, deepl_glossary_ids: ["undated"])

          translate_forest(translator, {"hello" => "Hello"})

          expect(calls.first).not_to have_key(:glossary)
        end

        it "honours a per-request override without listing the account's glossaries" do
          translator = build_translator(deepl_use_most_recent_glossary: true, deepl_glossary_ids: ["older"],
            deepl_options: {glossary_id: "explicit"})
          expect(client).not_to receive(:list_glossaries)

          translate_forest(translator, {"hello" => "Hello"})

          expect(calls.first[:glossary]).to eq("explicit")
        end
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

    # Pins the existing module API behaviour kept for deepl-rb 3.x.
    describe "with the deepl-rb 3.x module API" do
      let(:config) { Struct.new(:auth_key, :host, :version).new }

      before do
        hide_const("DeepL::Client")
        allow(DeepL).to receive(:configure).and_yield(config)
      end

      it "configures the module API with the API key, host and version" do
        build_translator(deepl_host: "https://api-free.deepl.com", deepl_version: "v2")

        expect(config.to_a).to eq(["dummy-key", "https://api-free.deepl.com", "v2"])
      end

      it "warns once that deepl-rb 3.x is deprecated and still translates" do
        allow(DeepL).to receive(:translate) do |values, _source, _target, _options|
          texts_for(values)
        end
        result = nil
        err = capture_stderr do
          result = translate_forest(build_translator, {"hello" => "Hello"})
          build_translator
        end

        expect(result).to eq("es" => {"hello" => "Hello"})
        expect(err.scan("[DEPRECATED]").size).to eq(1)
        expect(err).to include("`deepl-rb` 3.x is deprecated")
        expect(err).to include("Upgrade to `deepl-rb` 4.x")
      end

      it "passes the most recent matching glossary as glossary_id when requested" do
        glossaries = [glossary("newest", "2026-01-02T00:00:00Z"), glossary("older", "2026-01-01T00:00:00Z")]
        allow(DeepL).to receive(:glossaries).and_return(double(list: glossaries))
        calls = []
        allow(DeepL).to receive(:translate) do |values, _source, _target, options|
          calls << options
          texts_for(values)
        end

        translate_forest(build_translator(deepl_use_most_recent_glossary: true), {"hello" => "Hello"})

        expect(calls.first[:glossary_id]).to eq("newest")
        expect(calls.first).not_to have_key(:glossary)
      end

      it "translates through DeepL.translate with glossary_id and legacy options" do
        glossaries = [
          double(id: "gid-1", ready: true, source_lang: "en", target_lang: "fr"),
          double(id: "gid-2", ready: true, source_lang: "en", target_lang: "es")
        ]
        allow(DeepL).to receive(:glossaries).and_return(double(list: glossaries))
        calls = []
        allow(DeepL).to receive(:translate) do |values, source, target, options|
          calls << [values, source, target, options]
          texts_for(["Hola, <i18n>%{user}</i18n>!"])
        end
        translator = build_translator(deepl_glossary_ids: %w[gid-1 gid-2])

        result = translate_forest(translator, {"hello" => "Hello, %{user}!"})

        expect(result).to eq("es" => {"hello" => "Hola, %{user}!"})
        expect(calls).to eq([[["Hello, <i18n>%{user}</i18n>!"], "EN", "ES",
          {glossary_id: "gid-2", html_escape: true, ignore_tags: ["i18n"], preserve_formatting: true,
           tag_handling: "xml"}]])
      end

      it "maps aliased target locales" do
        calls = []
        allow(DeepL).to receive(:translate) do |values, source, target, _options|
          calls << [source, target]
          texts_for(values)
        end
        translator = build_translator(deepl_locale_aliases: {"pt" => "pt-br"})

        translate_forest(translator, {"hello" => "Hello"}, to: "pt")

        expect(calls).to eq([["EN", "PT-BR"]])
      end
    end
  end
end
