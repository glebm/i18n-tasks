# frozen_string_literal: true

require "i18n/tasks/translators/base_translator"
require "i18n/tasks/translators/unchanged_interpolations"
require "active_support/core_ext/string/filters"

module I18n::Tasks::Translators
  class OpenAiTranslator < BaseTranslator
    include ::I18n::Tasks::Data::LanguageNames
    include UnchangedInterpolations

    # max allowed texts per request
    BATCH_SIZE = 50
    DEFAULT_MODEL = "gpt-6-luna"
    # The default model reasons unless told not to, and rejects a temperature while it does.
    DEFAULT_MODEL_REASONING_EFFORT = "none"
    DEFAULT_SYSTEM_PROMPT = <<~PROMPT.squish
      You are a professional translator that translates content from the %{from} locale
      to the %{to} locale in an i18n locale array.

      The array has a structured format and contains multiple texts, each with its i18n key. Your task is
      to translate each of these texts and create a new array with the translated strings.

      HTML markups (enclosed in < and > characters) must not be changed under any circumstance.
      Variables (starting with %%{ and ending with }) must not be changed under any circumstance.

      Keep in mind the context of all the strings for a more accurate translation.
      It is CRITICAL you output only the result, without any additional information, code block syntax or comments.
    PROMPT
    # Added to every system prompt, also to a configured one, which may not mention keys or variables.
    JSON_FORMAT_INSTRUCTIONS_SYSTEM_PROMPT = <<~PROMPT.squish
      Each item of the array to translate is an object with a 'key' and a 'text'. Translate only the 'text'.
      The 'key' is the i18n key of the text: use it only to understand where and how the text is used.
      Keep variables such as %%{name} exactly as they are, and do not translate their names.
      Return the translations as a JSON object with a 'translations' array containing only the translated
      strings, one for each item and in the same order, without the keys.
    PROMPT

    def initialize(*)
      begin
        require "openai"
      rescue LoadError
        raise ::I18n::Tasks::CommandError, "Add gem 'ruby-openai' to your Gemfile to use this command"
      end
      super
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

    protected

    # @param [Array<[String, Object]>] list of key-value pairs
    # @return [Array<Hash{Symbol => String}>] each text with its key, as context for the model
    def to_values(list, opts)
      texts_with_keys(list, opts).map { |key, text| {key: key, text: text} }
    end

    private

    def translator
      @translator ||= OpenAI::Client.new(access_token: api_key, log_errors: true)
    end

    def api_key
      @api_key ||= begin
        key = @i18n_tasks.translation_config[:openai_api_key]
        fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.openai_translate.errors.no_api_key") if key.blank?

        key
      end
    end

    def model
      @model ||= @i18n_tasks.translation_config[:openai_model].presence || DEFAULT_MODEL
    end

    # Only what is configured, or 0 when reasoning is turned off: models that always reason reject a temperature.
    def temperature(effort)
      @i18n_tasks.translation_config[:openai_temperature].presence || (0.0 if effort == "none")
    end

    def reasoning_effort
      # Other models get no default: older ones, such as gpt-4o, reject the parameter.
      @i18n_tasks.translation_config[:openai_reasoning_effort].presence ||
        (DEFAULT_MODEL_REASONING_EFFORT if model == DEFAULT_MODEL)
    end

    def system_prompt(to_locale)
      prompt = if locale_prompts[to_locale].present?
        locale_prompts[to_locale]
      else
        @i18n_tasks.translation_config[:openai_system_prompt].presence || DEFAULT_SYSTEM_PROMPT
      end

      "#{prompt}\n#{JSON_FORMAT_INSTRUCTIONS_SYSTEM_PROMPT}"
    end

    def locale_prompts
      @locale_prompts ||= @i18n_tasks.translation_config[:openai_locale_prompts] || {}
    end

    def translate_values(list, from:, to:)
      return [] if list.empty?

      result = translate(list, from, to)
      # E.g. the objects of the request: they must not end up in the locale files
      if !result.is_a?(Array) || result.any? { |text| text.nil? || text.is_a?(Enumerable) }
        fail "Expected a list of translated strings"
      end

      @progress_bar.progress += list.size
      result.map(&:to_s) # the model may answer the text "2024" with a number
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
        temperature = temperature(effort)
        parameters[:temperature] = temperature if temperature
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
