# frozen_string_literal: true

require "i18n/tasks/translators/base_translator"
require "active_support/core_ext/string/filters"

module I18n::Tasks::Translators
  class OpenAiTranslator < BaseTranslator
    include ::I18n::Tasks::Data::LanguageNames

    # max allowed texts per request
    BATCH_SIZE = 50
    DEFAULT_SYSTEM_PROMPT = <<~PROMPT.squish
      You are a professional translator that translates content from the %{from} locale
      to the %{to} locale in an i18n locale array.

      The array has a structured format and contains multiple strings. Your task is to translate
      each of these strings and create a new array with the translated strings.

      HTML markups (enclosed in < and > characters) must not be changed under any circumstance.
      Variables (starting with %%{ and ending with }) must not be changed under any circumstance.

      Keep in mind the context of all the strings for a more accurate translation.
      It is CRITICAL you output only the result, without any additional information, code block syntax or comments.
    PROMPT
    JSON_FORMAT_INSTRUCTIONS_SYSTEM_PROMPT = <<~PROMPT.squish
      Return the translations as a JSON object with a 'translations' array containing the translated strings.
    PROMPT

    def initialize(*)
      begin
        require "openai"
      rescue LoadError
        raise ::I18n::Tasks::CommandError, "Add gem 'ruby-openai' to your Gemfile to use this command"
      end
      super
      check_base_uri_config! if base_uri
    end

    def options_for_translate_values(from:, to:, **options)
      options.merge(
        from: from,
        to: to
      )
    end

    def options_for_html
      {}
    end

    def options_for_plain
      {}
    end

    def translation_batches(list, _options)
      list.each_slice(BATCH_SIZE).to_a
    end

    def no_results_error_message
      I18n.t("i18n_tasks.openai_translate.errors.no_results")
    end

    private

    def translator
      @translator ||= OpenAI::Client.new(access_token: api_key, log_errors: true, uri_base: base_uri)
    end

    # @return [String, nil] the URL of another host with an OpenAI-compatible API
    def base_uri
      @i18n_tasks.translation_config[:openai_base_uri].presence
    end

    # Fails before any request, as every batch would fail the same way: the default model is OpenAI's own.
    def check_base_uri_config!
      if api_key_from_config_file.blank?
        fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.openai_translate.errors.no_api_key_for_base_uri")
      end
      return if @i18n_tasks.translation_config[:openai_model].present?

      fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.openai_translate.errors.no_model_for_base_uri")
    end

    def api_key
      @api_key ||= begin
        key = base_uri ? api_key_from_config_file : @i18n_tasks.translation_config[:openai_api_key]
        fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.openai_translate.errors.no_api_key") if key.blank?

        key
      end
    end

    # `translation_config` prefers OPENAI_API_KEY from the environment, which must not be sent to another host.
    def api_key_from_config_file
      (@i18n_tasks.config[:translation] || {}).with_indifferent_access[:openai_api_key]
    end

    def model
      @model ||= @i18n_tasks.translation_config[:openai_model].presence || "gpt-4o-mini"
    end

    def temperature
      @temperature ||= @i18n_tasks.translation_config[:openai_temperature].presence || 0.0
    end

    def reasoning_effort
      @i18n_tasks.translation_config[:openai_reasoning_effort].presence
    end

    def system_prompt(to_locale)
      prompt = if locale_prompts[to_locale].present?
        locale_prompts[to_locale]
      else
        @i18n_tasks.translation_config[:openai_system_prompt].presence || DEFAULT_SYSTEM_PROMPT
      end

      prompt.concat("\n#{JSON_FORMAT_INSTRUCTIONS_SYSTEM_PROMPT}")
    end

    def locale_prompts
      @locale_prompts ||= @i18n_tasks.translation_config[:openai_locale_prompts] || {}
    end

    def translate_values(list, from:, to:)
      return [] if list.empty?

      result = translate(list, from, to)
      @progress_bar.progress += result.size
      result
    end

    def translate(values, from, to)
      effort = reasoning_effort
      parameters = {
        model: model,
        messages: build_messages(values, from, to),
        response_format: {type: "json_object"}
      }

      parameters[:reasoning_effort] = effort if effort

      if effort && effort != "none"
        if @i18n_tasks.translation_config[:openai_temperature].present?
          fail ::I18n::Tasks::CommandError,
            "openai_temperature is not supported when openai_reasoning_effort is #{effort}"
        end
      else
        parameters[:temperature] = temperature
      end

      response = translator.chat(parameters: parameters)

      translations = response.dig("choices", 0, "message", "content")
      error = response["error"]

      fail "AI error: #{error}" if error.present?

      # Extract the array from the JSON object response
      JSON.parse(translations)["translations"]
    end

    def build_messages(values, from, to)
      [
        {
          role: "system",
          content: format(system_prompt(to), from: language_name(from), to: language_name(to))
        },
        {
          role: "user",
          content: "Translate this array: \n\n\n"
        },
        {
          role: "user",
          content: values.to_json
        }
      ]
    end
  end
end
