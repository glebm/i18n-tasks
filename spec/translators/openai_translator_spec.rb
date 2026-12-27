# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/commands"
require "i18n/tasks/translators/openai_translator"
require "openai"

RSpec.describe "OpenAI Translation" do
  nil_value_test = ["nil-value-key", nil, nil]
  empty_value_test = ["empty-value-key", "", ""]
  text_test = ["hello", "Hello, %{user} O'Neill!", "¡Hola, %{user} O'Neill!"]
  text_test_multiline = [
    "hello_multiline",
    "Hello,\n%{user}\nO'Neill!",
    "¡Hola,\n%{user}\nO'Neill!"
  ]
  html_test = ["html-key.html", "Hello, <b>%{user} O'neill</b>", "Hola, <b>%{user} O'neill</b>"]
  html_test_plrl = ["html-key.html.one", "<b>Hello %{count}</b>", "<b>Hola %{count}</b>"]
  html_test_multiline = [
    "html-key.html.multiline_html",
    "<b>Hello</b>\n<b>%{user}</b>",
    "<b>Hola</b>\n<b>%{user}</b>"
  ]
  html_test_multiline_indentation = [
    "html-key.html.multiline_indentation_html",
    "<p>Hello</p>\n<ul>\n  <li>%{user}</li>\n  <li>\n    %{user2}\n  </li>\n  <li>Dog</li>\n<ul>\n",
    "<p>Hola</p>\n<ul>\n  <li>%{user}</li>\n  <li>\n    %{user2}\n  </li>\n  <li>Perro</li>\n<ul>\n"
  ]
  array_test = ["array-key", ["Hello.", nil, "", "Goodbye."], ["Hola.", nil, "", "Adiós."]]
  fixnum_test = ["numeric-key", 1, 1]
  ref_key_test = ["ref-key", :reference, :reference]

  delegate :i18n_task, :in_test_app_dir, :run_cmd, to: :TestCodebase
  let(:task) { i18n_task }

  before do
    TestCodebase.setup("config/locales/en.yml" => "", "config/locales/es.yml" => "")
  end

  after do
    TestCodebase.teardown
  end

  describe "real world test" do
    it "translates all missing keys", :real_api do
      skip "OPENAI_API_KEY env var not set" unless ENV["OPENAI_API_KEY"]
      skip "OPENAI_API_KEY env var is empty" if ENV["OPENAI_API_KEY"].empty?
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

        run_cmd "translate-missing", "--backend=openai"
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

  describe "stubbed test" do
    around do |example|
      original_value = ENV.fetch("OPENAI_API_KEY", nil)
      ENV["OPENAI_API_KEY"] = "stubbed_value"
      example.run
      ENV["OPENAI_API_KEY"] = original_value
    end

    context "when configuring reasoning effort" do
      let(:client) { instance_double(OpenAI::Client) }
      let(:translator) { I18n::Tasks::Translators::OpenAiTranslator.new(task) }
      let(:response) do
        {"choices" => [{"message" => {"content" => {"translations" => ["Hola"]}.to_json}}]}
      end

      before do
        allow(OpenAI::Client).to receive(:new).and_return(client)
      end

      it "sends temperature when reasoning effort is none" do
        task.config = {translation: {openai_reasoning_effort: "none", openai_temperature: 1}}

        expect(client).to receive(:chat) do |parameters:|
          expect(parameters).to include(reasoning_effort: "none", temperature: 1)
          response
        end

        expect(translator.send(:translate, ["Hello"], "en", "es")).to eq(["Hola"])
      end

      it "omits temperature when reasoning is enabled" do
        task.config = {translation: {openai_reasoning_effort: "low"}}

        expect(client).to receive(:chat) do |parameters:|
          expect(parameters).to include(reasoning_effort: "low")
          expect(parameters).not_to have_key(:temperature)
          response
        end

        expect(translator.send(:translate, ["Hello"], "en", "es")).to eq(["Hola"])
      end

      it "rejects an explicit temperature when reasoning is enabled" do
        task.config = {translation: {openai_reasoning_effort: "low", openai_temperature: 1}}

        expect(client).not_to receive(:chat)
        expect { translator.send(:translate, ["Hello"], "en", "es") }
          .to raise_error(I18n::Tasks::CommandError, /openai_temperature is not supported/)
      end
    end

    context "with openai_base_uri" do
      let(:other_host) do
        {openai_base_uri: "https://llm.example.com/v1", openai_api_key: "other-key", openai_model: "other/model"}
      end

      def translator_with(translation)
        task.config = {translation: translation}
        I18n::Tasks::Translators::OpenAiTranslator.new(task)
      end

      # The around block sets OPENAI_API_KEY, which must not reach the other host
      it "sends requests to that host with the key from the config" do
        client = instance_double(OpenAI::Client)
        expect(OpenAI::Client).to receive(:new) do |options|
          expect(options).to include(uri_base: "https://llm.example.com/v1", access_token: "other-key")
          client
        end
        expect(client).to receive(:chat) do |parameters:|
          expect(parameters).to include(model: "other/model")
          {"choices" => [{"message" => {"content" => {"translations" => ["Hola"]}.to_json}}]}
        end

        expect(translator_with(other_host).send(:translate, ["Hello"], "en", "es")).to eq(["Hola"])
      end

      it "fails without a key in the config, even with OPENAI_API_KEY set" do
        expect(OpenAI::Client).not_to receive(:new)
        expect { translator_with(other_host.except(:openai_api_key)) }
          .to raise_error(I18n::Tasks::CommandError, /OPENAI_API_KEY environment variable is not sent/)
      end

      it "fails without a model" do
        expect { translator_with(other_host.except(:openai_model)) }
          .to raise_error(I18n::Tasks::CommandError, /Set translation.openai_model/)
      end

      it "uses the model from the config rather than OPENAI_MODEL" do
        ENV["OPENAI_MODEL"] = "gpt-from-env"
        expect(translator_with(other_host).send(:model)).to eq("other/model")
        expect { translator_with(other_host.except(:openai_model)) }.to raise_error(I18n::Tasks::CommandError)
      ensure
        ENV.delete("OPENAI_MODEL")
      end

      it "sends nothing from the app's global OpenAI configuration" do
        allow(OpenAI).to receive(:configuration).and_return(
          OpenAI::Configuration.new.tap do |c|
            c.api_type = :azure
            c.organization_id = "org-1"
            c.extra_headers = {"Helicone-Auth" => "Bearer secret"}
          end
        )
        headers = translator_with(other_host).send(:translator).send(:headers).compact
        expect(headers).to eq("Content-Type" => "application/json", "Authorization" => "Bearer other-key")
      end

      it "keeps using OPENAI_API_KEY for OpenAI when the setting is blank" do
        translator = translator_with({openai_base_uri: "", openai_api_key: "config-key"})
        expect(OpenAI::Client).to receive(:new).with({access_token: "stubbed_value", log_errors: true})
        translator.send(:translator)
      end
    end

    context "when translating to spanish" do
      it "translates missing" do
        client = instance_double(OpenAI::Client)
        allow(OpenAI::Client).to receive(:new).and_return(client)

        allow(client).to receive(:chat).with(
          parameters: {
            messages: array_including(
              hash_including(
                role: "system",
                content: a_string_including(
                  "translates content from the English locale to the Spanish locale in an i18n locale array"
                )
              ),
              hash_including(
                content: a_string_including("Translate this array:"),
                role: "user"
              ),
              hash_including(
                content: a_string_including("Hello, X__0 O'Neill!"),
                role: "user"
              )
            ),
            model: "gpt-4o-mini",
            response_format: {type: "json_object"},
            temperature: 0.0
          }
        ).and_return(
          "choices" => [
            {
              "message" => {
                "content" => {
                  "translations" => [
                    "¡Hola, X__0 O'Neill!"

                  ]
                }.to_json
              }
            }
          ]
        )

        in_test_app_dir do
          task.data[:en] = build_tree(
            "en" => {
              "common" => {
                "hello" => "Hello, %{user} O'Neill!"
              }
            }
          )
          task.data[:es] = build_tree("es" => {"placeholder" => "need something here"})
          run_cmd "translate-missing", "--backend=openai", "--locales=es"

          expect(task.t("common.hello", "es")).to eq("¡Hola, %{user} O'Neill!")
        end
      end
    end

    context "when translating to ukrainian" do
      before do
        TestCodebase.setup("config/locales/en.yml" => "", "config/locales/uk.yml" => "")
      end

      it "translates missing" do
        client = instance_double(OpenAI::Client)
        allow(OpenAI::Client).to receive(:new).and_return(client)

        allow(client).to receive(:chat).with(
          parameters: {
            messages: array_including(
              hash_including(
                role: "system",
                content: a_string_including("translates content from the English locale to the Ukrainian locale")
              ),
              hash_including(
                content: a_string_including("Translate this array:"),
                role: "user"
              ),
              hash_including(
                content: a_string_including("Hello, X__0 O'Neill!"),
                role: "user"
              )
            ),
            model: "gpt-4o-mini",
            response_format: {type: "json_object"},
            temperature: 0.0
          }
        ).and_return(
          "choices" => [
            {
              "message" => {
                "role" => "assistant",
                "content" => {
                  "translations" => [
                    "Привіт, X__0 O'Neill!"

                  ]
                }.to_json,
                "refusal" => nil,
                "annotations" => []
              }
            }
          ]
        )

        in_test_app_dir do
          task.data[:en] = build_tree(
            "en" => {
              "common" => {
                "hello" => "Hello, %{user} O'Neill!"
              }
            }
          )
          task.data[:uk] = build_tree("uk" => {"placeholder" => "need something here"})
          run_cmd "translate-missing", "--backend=openai", "--locales=uk"

          expect(task.t("common.hello", "uk")).to eq("Привіт, %{user} O'Neill!")
        end
      end
    end

    context "when using per-locale prompts" do
      before do
        TestCodebase.setup(
          "config/locales/en.yml" => "",
          "config/locales/es.yml" => "",
          "config/i18n-tasks.yml" => {
            translation: {
              backend: :openai,
              openai_api_key: "stubbed_value",
              openai_locale_prompts: {
                es: "Custom Spanish prompt for %{from} to %{to}: Use informal language and Mexican expressions."
              }
            }
          }.to_yaml
        )
      end

      it "uses locale-specific prompt for Spanish" do
        client = instance_double(OpenAI::Client)
        allow(OpenAI::Client).to receive(:new).and_return(client)

        allow(client).to receive(:chat).with(
          parameters: {
            messages: array_including(
              hash_including(
                role: "system",
                content: a_string_including("Custom Spanish prompt for English to Spanish: Use informal language and Mexican expressions.")
              )
            ),
            model: "gpt-4o-mini",
            response_format: {type: "json_object"},
            temperature: 0.0
          }
        ).and_return(
          "choices" => [
            {
              "message" => {
                "content" => {
                  "translations" => [
                    "¡Órale, qué tal X__0!"
                  ]
                }.to_json
              }
            }
          ]
        )

        in_test_app_dir do
          task.data[:en] = build_tree(
            "en" => {
              "common" => {
                "hello" => "Hello, %{user}!"
              }
            }
          )
          task.data[:es] = build_tree("es" => {"placeholder" => "need something here"})
          run_cmd "translate-missing", "--backend=openai", "--locales=es"

          expect(task.t("common.hello", "es")).to eq("¡Órale, qué tal %{user}!")
        end
      end

      it "falls back to default prompt for locales without custom prompts" do
        client = instance_double(OpenAI::Client)
        allow(OpenAI::Client).to receive(:new).and_return(client)

        allow(client).to receive(:chat).with(
          parameters: {
            messages: array_including(
              hash_including(
                role: "system",
                content: a_string_including("You are a professional translator that translates content from the English locale to the French locale")
              )
            ),
            model: "gpt-4o-mini",
            response_format: {type: "json_object"},
            temperature: 0.0
          }
        ).and_return(
          "choices" => [
            {
              "message" => {
                "content" => {
                  "translations" => [
                    "Bonjour, X__0!"
                  ]
                }.to_json
              }
            }
          ]
        )

        TestCodebase.setup(
          "config/locales/en.yml" => "",
          "config/locales/fr.yml" => ""
        )

        in_test_app_dir do
          task.data[:en] = build_tree(
            "en" => {
              "common" => {
                "hello" => "Hello, %{user}!"
              }
            }
          )
          task.data[:fr] = build_tree("fr" => {"placeholder" => "need something here"})
          run_cmd "translate-missing", "--backend=openai", "--locales=fr"

          expect(task.t("common.hello", "fr")).to eq("Bonjour, %{user}!")
        end
      end
    end
  end
end
