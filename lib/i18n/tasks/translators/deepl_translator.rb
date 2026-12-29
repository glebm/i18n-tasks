# frozen_string_literal: true

require "i18n/tasks/translators/base_translator"
require "time"

module I18n::Tasks::Translators
  class DeeplTranslator < BaseTranslator
    # max allowed texts per request
    BATCH_SIZE = 50
    # those languages must be specified with their sub-kind e.g en-us
    SPECIFIC_TARGETS = %w[en pt].freeze

    def initialize(*)
      begin
        require "deepl"
      rescue LoadError
        raise ::I18n::Tasks::CommandError, "Add gem 'deepl-rb' to your Gemfile to use this command"
      end
      super
      configure_api_key!
    end

    protected

    def translate_values(list, from:, to:, **options)
      return [] if list.empty?

      source_locale = to_deepl_source_locale(from)
      target_locale = to_deepl_target_locale(to)
      options = options_with_glossary(options, source_locale, target_locale)
      res = if client_api?
        deepl_client.translate_text(
          list,
          source_locale,
          target_locale,
          **client_translate_options(options)
        )
      else
        DeepL.translate(
          list,
          source_locale,
          target_locale,
          options
        )
      end
      results = if res.is_a?(DeepL::Resources::Text)
        [res.text]
      else
        res.map(&:text)
      end

      @progress_bar.progress += list.size
      results
    end

    def options_for_translate_values(**options)
      extra_options = @i18n_tasks.translation_config[:deepl_options]&.symbolize_keys || {}

      extra_options.merge({ignore_tags: %w[i18n]}).merge(options)
    end

    def options_for_html
      {tag_handling: "xml"}
    end

    def options_for_plain
      {preserve_formatting: true, tag_handling: "xml", html_escape: true}
    end

    def translation_batches(list, _options)
      list.each_slice(BATCH_SIZE).to_a
    end

    # @param [String] value
    # @return [String] 'hello, %{name}' => 'hello, <i18n>%{name}</i18n>'
    def replace_interpolations(value)
      value.gsub(INTERPOLATION_KEY_RE, '<i18n>\0</i18n>')
    end

    # @param [String] untranslated
    # @param [String] translated
    # @return [String] 'hello, <i18n>%{name}</i18n>' => 'hello, %{name}'
    def restore_interpolations(untranslated, translated)
      return translated if untranslated !~ INTERPOLATION_KEY_RE

      translated.gsub(%r{</?i18n>}, "")
    rescue => e
      raise_interpolation_error(untranslated, translated, e)
    end

    def no_results_error_message
      I18n.t("i18n_tasks.deepl_translate.errors.no_results")
    end

    private

    # Convert 'es-ES' to 'ES', en-us to EN
    def to_deepl_source_locale(locale)
      locale.to_s.split("-", 2).first.upcase
    end

    # Convert 'es-ES' to 'ES' but warn about locales requiring a specific variant
    def to_deepl_target_locale(locale)
      locale_aliases = @i18n_tasks.translation_config[:deepl_locale_aliases]
      locale = locale_aliases[locale.to_s.downcase] || locale if locale_aliases.is_a?(Hash)

      loc, sub = locale.to_s.split("-")
      if SPECIFIC_TARGETS.include?(loc)
        # Must see how the deepl api evolves, so this could be an error in the future
        warn_deprecated I18n.t("i18n_tasks.deepl_translate.errors.specific_target_missing") unless sub
        locale.to_s.upcase
      else
        loc.upcase
      end
    end

    def configure_api_key!
      api_key = @i18n_tasks.translation_config[:deepl_api_key]
      host = @i18n_tasks.translation_config[:deepl_host]
      version = @i18n_tasks.translation_config[:deepl_version]
      fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.deepl_translate.errors.no_api_key") if api_key.blank?

      @deepl_api_key = api_key
      @deepl_host = host
      if client_api?
        if version.present? && MUTEX.synchronize { DEPRECATED_METHODS_WARNED.add?("deepl_version") }
          warn_deprecated "`deepl_version` is deprecated and has no effect with `deepl-rb` 4.x. " \
                          "Remove `deepl_version` from your config."
        end
        return
      end

      if MUTEX.synchronize { DEPRECATED_METHODS_WARNED.add?("deepl-rb 3.x") }
        warn_deprecated "`deepl-rb` 3.x is deprecated and will be removed in the next major release. " \
                        "Upgrade to `deepl-rb` 4.x."
      end
      DeepL.configure do |config|
        config.auth_key = api_key
        config.host = host unless host.blank?
        config.version = version unless version.blank?
      end
    end

    # deepl-rb 4.x only exposes DeepL::Client, while 3.10 has DeepL::Client without list_glossaries
    # and still needs the module API to keep glossary support.
    def client_api?
      defined?(DeepL::Client) && DeepL::Client.method_defined?(:list_glossaries)
    end

    def deepl_client
      @deepl_client ||= begin
        options = {timeout: 60}
        server_url = @deepl_host.presence || ENV["DEEPL_SERVER_URL"].presence
        options[:server_url] = server_url if server_url
        DeepL::Client.new(@deepl_api_key, **options)
      end
    end

    # html_escape is handled by BaseTranslator and is not a DeepL::Client#translate_text option.
    # deepl-rb 4.x renamed the glossary_id option to glossary and rejects unknown options.
    def client_translate_options(options)
      options = options.except(:html_escape, "html_escape").symbolize_keys
      options[:glossary] = options.delete(:glossary_id) if options.key?(:glossary_id)
      options
    end

    def options_with_glossary(options, source_locale, target_locale)
      glossary_option = client_api? ? :glossary : :glossary_id
      return options if options.key?(glossary_option) || options.key?(:glossary_id)

      gid = glossary_id(source_locale, target_locale.split("-").first)
      gid ? options.merge(glossary_option => gid) : options
    end

    def glossary_id(source, target)
      config = @i18n_tasks.translation_config
      if config[:deepl_use_most_recent_glossary] == true
        return most_recent_glossary_ids[[source, target]]
      end

      ids = config[:deepl_glossary_ids]
      return unless ids

      # Keep the first configured ID as a fallback for accounts that cannot list glossaries.
      matches = ready_glossaries.fetch([source, target], [])
      matches.find { |glossary| ids.include?(glossary.id) }&.id || ids.first
    end

    def ready_glossaries
      @ready_glossaries ||= begin
        list = client_api? ? deepl_client.list_glossaries : DeepL.glossaries.list
        list.select(&:ready).group_by { |glossary| [glossary.source_lang.upcase, glossary.target_lang.upcase] }
      end
    end

    def most_recent_glossary_ids
      @most_recent_glossary_ids ||= ready_glossaries.transform_values do |glossaries|
        dated = glossaries.filter_map do |glossary|
          [Time.iso8601(glossary.creation_time.to_s), glossary.id]
        rescue ArgumentError
          # A missing or invalid timestamp cannot establish recency.
          next
        end
        dated.max_by(&:first)&.last
      end
    end
  end
end
