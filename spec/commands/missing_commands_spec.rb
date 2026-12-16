# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Missing commands" do
  delegate :run_cmd, to: :TestCodebase

  let(:missing_keys) { {"a" => "A", "ref" => :ref} }
  let(:config) { {base_locale: "en", locales: %w[es fr]} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => config.to_yaml,
      "config/locales/es.yml" => {"es" => missing_keys}.to_yaml
    }
  end

  describe "#add_missing" do
    describe "adds the missing keys to base locale first, then to other locales" do
      it "with -v argument" do
        run_cmd "add-missing", "-vTRME"
        created_keys = missing_keys.dup
        created_keys["a"] = "TRME"
        expect(YAML.load_file("config/locales/en.yml")).to eq("en" => created_keys)
        expect(YAML.load_file("config/locales/fr.yml")).to eq("fr" => created_keys)
      end

      it "applies a -v pattern with %{value} once in the other locales" do
        run_cmd "add-missing", "-v", "TRME %{value}"
        expect(YAML.load_file("config/locales/en.yml")["en"]).to include("a" => "TRME A")
        expect(YAML.load_file("config/locales/fr.yml")["fr"]).to include("a" => "TRME A")
      end
    end

    context "when values are not strings" do
      let(:missing_keys) { {"steps" => %w[One Two], "count" => 3, "enabled" => true, "disabled" => false, "none" => []} }

      it "copies them as they are, without YAML aliases between locales" do
        output = run_cmd "add-missing", "-fyaml"
        expect(YAML.load_file("config/locales/en.yml")).to eq("en" => missing_keys)
        expect(YAML.load_file("config/locales/fr.yml")).to eq("fr" => missing_keys)
        expect(output).not_to include("&1")
      end
    end
  end

  describe "#missing" do
    describe "returns missing keys" do
      it "with -t diff argument" do
        expect(YAML.load(run_cmd("missing", "-tdiff", "-fyaml"))).to eq("en" => missing_keys)
      end

      it "with -t used argument" do
        expect(YAML.load(run_cmd("missing", "-tused", "-fyaml"))).to eq({})
      end

      it "with -t plural argument" do
        expect(YAML.load(run_cmd("missing", "-tplural", "-fyaml"))).to eq({})
      end

      it "with invalid -t argument" do
        expect { run_cmd "missing", "-tinvalid" }.to raise_error(I18n::Tasks::CommandError)
      end
    end
  end

  describe "#translate_missing" do
    it "defaults the backend to google when not specified" do
      google_double = instance_double(I18n::Tasks::Translators::GoogleTranslator)
      allow(I18n::Tasks::Translators::GoogleTranslator).to receive(:new).and_return(google_double)
      allow(google_double).to receive(:translate_forest).and_return(I18n::Tasks::BaseTask.new.empty_forest)
      expect(google_double).to receive(:translate_forest)

      run_cmd "translate-missing"
    end

    it "gives the backend a forest whose roots are the locales, and writes what it returns" do
      received = nil
      task = nil
      backend = Object.new
      backend.define_singleton_method(:translate_forest) do |forest, from|
        received = [from, forest.map(&:key), forest.key_names(root: true)]
        # A backend may change what it is given: none of it may be the stored data
        forest.leaves { |node| node.data[:changed] = true }
        forest.set_each_value!("T %{key}")
      end
      allow(I18n::Tasks::Translators::GoogleTranslator).to receive(:new) { |i18n| (task = i18n) && backend }

      run_cmd "translate-missing", "-f", "es", "-p", "a"

      expect(received).to eq ["es", %w[en fr], %w[en.a fr.a]]
      expect(YAML.load_file("config/locales/es.yml")).to eq("es" => missing_keys)
      stored_es = task.data["es"]
      expect(stored_es.to_hash).to eq("es" => missing_keys)
      stored_es.leaves { |node| expect(node.data).not_to include(:changed) }
      expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"a" => "T en.a"})
      expect(YAML.load_file("config/locales/fr.yml")).to eq("fr" => {"a" => "T fr.a"})
    end

    context "with blank and dotted key segments" do
      let(:missing_keys) { {"a.b" => "Dotted", "a" => {"b" => "Nested"}, "nested" => {"" => "Blank"}} }

      it "writes the translations under the same keys" do
        allow(I18n::Tasks::Translators::GoogleTranslator).to receive(:new).and_wrap_original do |original, *args|
          original.call(*args).tap do |translator|
            allow(translator).to receive_messages(api_key: "key")
            allow(translator).to receive(:translate) { |texts:, **| texts.map { |text| "T #{text}" } }
          end
        end

        run_cmd "translate-missing", "-f", "es", "fr"

        expect(YAML.load_file("config/locales/fr.yml")).to eq(
          "fr" => {"a.b" => "T Dotted", "a" => {"b" => "T Nested"}, "nested" => {"" => "T Blank"}}
        )
      end
    end

    it "errors when invalid backend is specified" do
      invalid = "awesome-translate"

      expect { run_cmd "translate-missing", "-b #{invalid}" }.to(
        raise_error(
          I18n::Tasks::CommandError,
          I18n.t("i18n_tasks.cmd.errors.invalid_backend",
            invalid: invalid, valid: I18n::Tasks::Command::Options::Locales::TRANSLATION_BACKENDS * ", ")
        )
      )
    end

    context "when backend is specified in config" do
      let(:config) { {base_locale: "en", locales: %w[es fr], translation: {backend: "deepl"}} }

      it "uses the backend from the configuration" do
        deepl_double = instance_double(I18n::Tasks::Translators::DeeplTranslator)
        allow(I18n::Tasks::Translators::DeeplTranslator).to receive(:new).and_return(deepl_double)
        allow(deepl_double).to receive(:translate_forest).and_return(I18n::Tasks::BaseTask.new.empty_forest)
        expect(deepl_double).to receive(:translate_forest)

        run_cmd "translate-missing"
      end
    end
  end
end
