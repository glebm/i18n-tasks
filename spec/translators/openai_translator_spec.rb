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

    context "when choosing the model" do
      let(:client) { instance_double(OpenAI::Client) }

      # @return [Hash] the parameters of the request made with this `translation` config
      def request_parameters(translation)
        task.config = {translation: translation}
        sent = nil
        allow(OpenAI::Client).to receive(:new).and_return(client)
        allow(client).to receive(:chat) do |parameters:|
          sent = parameters
          {"choices" => [{"message" => {"content" => {"translations" => ["Hola"]}.to_json}}]}
        end
        I18n::Tasks::Translators::OpenAiTranslator.new(task).send(:translate, ["Hello"], "en", "es")
        sent
      end

      it "defaults to a model that takes a temperature only without reasoning" do
        expect(request_parameters({})).to include(model: "gpt-6-luna", reasoning_effort: "none", temperature: 0.0)
      end

      it "turns reasoning off when the default model is configured by name" do
        expect(request_parameters({openai_model: "gpt-6-luna"})).to include(reasoning_effort: "none", temperature: 0.0)
      end

      it "keeps a configured temperature with the default model" do
        expect(request_parameters({openai_temperature: 0.7})).to include(reasoning_effort: "none", temperature: 0.7)
      end

      it "keeps a configured reasoning effort with the default model" do
        parameters = request_parameters({openai_reasoning_effort: "low"})

        expect(parameters).to include(model: "gpt-6-luna", reasoning_effort: "low")
        expect(parameters).not_to have_key(:temperature)
      end

      # Pins the behaviour from before the default model needed a reasoning effort: gpt-4o rejects the parameter
      it "sends no reasoning effort to another model" do
        parameters = request_parameters({openai_model: "gpt-4o"})

        expect(parameters).to include(model: "gpt-4o")
        expect(parameters).not_to have_key(:reasoning_effort)
      end

      # Models that always reason reject a temperature
      it "sends no temperature to another model unless it is configured" do
        expect(request_parameters({openai_model: "gpt-6.2-sol"})).not_to have_key(:temperature)
        expect(request_parameters({openai_model: "gpt-4o", openai_temperature: 0})).to include(temperature: 0)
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
                content: a_string_including("Hello, %{user} O'Neill!"),
                role: "user"
              )
            ),
            model: "gpt-6-luna",
            reasoning_effort: "none",
            response_format: {type: "json_object"},
            temperature: 0.0
          }
        ).and_return(
          "choices" => [
            {
              "message" => {
                "content" => {
                  "translations" => [
                    "¡Hola, %{user} O'Neill!"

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

    context "when sending keys and interpolations" do
      let(:client) { instance_double(OpenAI::Client) }
      let(:requests) { [] }

      # @return [Hash] what is written for `es`, with the model answering `translations`
      def translate(texts, translations, config = {})
        task.config = {translation: config}
        allow(OpenAI::Client).to receive(:new).and_return(client)
        allow(client).to receive(:chat) do |parameters:|
          requests << parameters[:messages]
          {"choices" => [{"message" => {"content" => {"translations" => translations}.to_json}}]}
        end
        forest = I18n::Tasks::Data::Tree::Siblings.from_nested_hash("es" => texts)
        task.translate_forest(forest, from: "en", backend: :openai).to_hash["es"]
      end

      it "sends each text with its key, without the locale, and with its interpolations" do
        result = silence_stderr do
          translate(
            {"cart" => {"items" => "%{count} items", "steps" => ["Pay", nil, "", "Done"]}, "open" => "Open"},
            ["%{count} artículos", "Pagar", "Listo", "Abrir"]
          )
        end

        expect(JSON.parse(requests.first.last[:content])).to eq([
          {"key" => "cart.items", "text" => "%{count} items"},
          {"key" => "cart.steps", "text" => "Pay"},
          {"key" => "cart.steps", "text" => "Done"},
          {"key" => "open", "text" => "Open"}
        ])
        expect(result).to eq(
          "cart" => {"items" => "%{count} artículos", "steps" => ["Pagar", nil, "", "Listo"]}, "open" => "Abrir"
        )
      end

      {
        "openai_system_prompt" => {openai_system_prompt: +"Translate from %{from} to %{to}."},
        "openai_locale_prompts" => {openai_locale_prompts: {"es" => +"Translate from %{from} to %{to}."}}
      }.each do |setting, config|
        it "explains keys and interpolations after the prompt of #{setting}" do
          silence_stderr { translate({"open" => "Open"}, ["Abrir"], config) }

          expect(requests.first.first[:content])
            .to start_with("Translate from English to Spanish.")
            .and include("Translate only the 'text'", "Keep variables such as %{name} exactly as they are")
        end
      end

      it "writes a number that the model answers with as a string" do
        result = silence_stderr { translate({"open" => "Open", "year" => "2024"}, ["Abrir", 2024]) }

        expect(result).to eq("open" => "Abrir", "year" => "2024")
      end

      it "writes nothing when the model answers with keys and texts instead of strings" do
        result = nil

        expect { result = translate({"open" => "Open"}, [{"key" => "open", "text" => "Abrir"}]) }
          .to output(/Expected a list of translated strings/).to_stderr
        expect(result).to be_blank
      end

      it "says so when the model answers with more texts than it was sent" do
        expect { translate({"open" => "Open"}, %w[Abrir Abierto]) }
          .to output(/Expected 1 translations, got 2/).to_stderr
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
                content: a_string_including("Hello, %{user} O'Neill!"),
                role: "user"
              )
            ),
            model: "gpt-6-luna",
            reasoning_effort: "none",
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
                    "Привіт, %{user} O'Neill!"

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
            model: "gpt-6-luna",
            reasoning_effort: "none",
            response_format: {type: "json_object"},
            temperature: 0.0
          }
        ).and_return(
          "choices" => [
            {
              "message" => {
                "content" => {
                  "translations" => [
                    "¡Órale, qué tal %{user}!"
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
            model: "gpt-6-luna",
            reasoning_effort: "none",
            response_format: {type: "json_object"},
            temperature: 0.0
          }
        ).and_return(
          "choices" => [
            {
              "message" => {
                "content" => {
                  "translations" => [
                    "Bonjour, %{user}!"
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

    context "when translating several batches" do
      {
        "the default prompt" => {},
        "a configured prompt" => {openai_system_prompt: +"Translate from %{from} to %{to}."},
        "a locale prompt" => {openai_locale_prompts: {"es" => +"Translate from %{from} to Mexican Spanish."}}
      }.each do |description, translation|
        it "sends the same system prompt with every batch for #{description}" do
          task.config = {translation: translation}
          client = instance_double(OpenAI::Client)
          allow(OpenAI::Client).to receive(:new).and_return(client)
          prompts = []
          allow(client).to receive(:chat) do |parameters:|
            prompts << parameters[:messages].first[:content]
            {"choices" => [{"message" => {"content" => {"translations" => ["Hola"]}.to_json}}]}
          end

          translator = I18n::Tasks::Translators::OpenAiTranslator.new(task)
          3.times { translator.send(:translate, ["Hello"], "en", "es") }

          expect(prompts.size).to eq(3)
          expect(prompts.uniq.size).to eq(1)
          expect(prompts.first.scan("Return the translations as a JSON object").size).to eq(1)
        end
      end
    end
  end
end
