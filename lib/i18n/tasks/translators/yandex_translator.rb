# frozen_string_literal: true

require "i18n/tasks/translators/base_translator"

module I18n::Tasks::Translators
  class YandexTranslator < BaseTranslator
    def initialize(*)
      warn_deprecated_backend
      begin
        require "yandex-translator"
      rescue LoadError
        raise ::I18n::Tasks::CommandError, "Add gem 'yandex-translator' to your Gemfile to use this command"
      end
      super
    end

    protected

    # Once per process, as `warn_deprecated_method` warns.
    def warn_deprecated_backend
      first = MUTEX.synchronize { DEPRECATED_METHODS_WARNED.add?("yandex translation backend") }
      return unless first

      warn_deprecated "The yandex translation backend is deprecated and will be removed in the next major release. " \
                      "Yandex stopped its free Translate API in 2020, and the yandex-translator gem it needs has had " \
                      "no release since. Use another translation backend, such as deepl, google or openai."
    end

    def translate_values(list, **options)
      result = list.map { |item| translator.translate(item, options) }

      @progress_bar.progress += result.size

      result
    end

    def options_for_translate_values(from:, to:, **options)
      options.merge(
        from: to_yandex_compatible_locale(from),
        to: to_yandex_compatible_locale(to)
      )
    end

    def options_for_html
      {format: "html"}
    end

    def options_for_plain
      {format: "plain"}
    end

    def translation_batches(list, _options)
      list.each_slice(1).to_a
    end

    def no_results_error_message
      I18n.t("i18n_tasks.yandex_translate.errors.no_results")
    end

    private

    # Convert 'es-ES' to 'es'
    def to_yandex_compatible_locale(locale)
      return locale unless locale.include?("-")

      locale.split("-", 2).first
    end

    def translator
      @translator ||= Yandex::Translator.new(api_key)
    end

    def api_key
      @api_key ||= begin
        key = @i18n_tasks.translation_config[:yandex_api_key]
        fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.yandex_translate.errors.no_api_key") if key.blank?

        key
      end
    end
  end
end
