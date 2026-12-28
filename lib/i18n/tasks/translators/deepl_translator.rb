# frozen_string_literal: true

require "i18n/tasks/translators/base_translator"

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
      unless client_api?
        fail ::I18n::Tasks::CommandError, "i18n-tasks 2.0 needs `deepl-rb` 4.0 or later. Upgrade it in your Gemfile."
      end
      fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.deepl_translate.errors.no_api_key") if deepl_api_key.blank?
    end

    # Checks the target locales first, so that nothing is sent to DeepL when one of them needs a variant.
    def translate_forest(forest, from)
      forest.each { |root| to_deepl_target_locale(root.key) }
      super
    end

    protected

    def translate_values(list, from:, to:, **options)
      return [] if list.empty?

      source_locale = to_deepl_source_locale(from)
      target_locale = to_deepl_target_locale(to)
      options = options_with_glossary(options, source_locale, target_locale)
      res = deepl_client.translate_text(
        list,
        source_locale,
        target_locale,
        **client_translate_options(options)
      )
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

    # Convert 'es-ES' to 'ES' but fail for locales requiring a specific variant
    def to_deepl_target_locale(locale)
      locale_aliases = @i18n_tasks.translation_config[:deepl_locale_aliases]
      locale = locale_aliases[locale.to_s.downcase] || locale if locale_aliases.is_a?(Hash)

      loc, sub = locale.to_s.split("-")
      if SPECIFIC_TARGETS.include?(loc)
        unless sub
          fail ::I18n::Tasks::CommandError,
            I18n.t("i18n_tasks.deepl_translate.errors.specific_target_missing", target: loc)
        end
        locale.to_s.upcase
      else
        loc.upcase
      end
    end

    def deepl_api_key
      @i18n_tasks.translation_config[:deepl_api_key]
    end

    # deepl-rb 3.10 has DeepL::Client too, but without list_glossaries.
    def client_api?
      defined?(DeepL::Client) && DeepL::Client.method_defined?(:list_glossaries)
    end

    def deepl_client
      @deepl_client ||= begin
        options = {timeout: 60}
        server_url = @i18n_tasks.translation_config[:deepl_host].presence || ENV["DEEPL_SERVER_URL"].presence
        options[:server_url] = server_url if server_url
        DeepL::Client.new(deepl_api_key, **options)
      end
    end

    # html_escape is handled by BaseTranslator and is not a DeepL::Client#translate_text option.
    # deepl-rb 4.x renamed the glossary_id option to glossary and rejects unknown options.
    def client_translate_options(options)
      options = options.except(:html_escape, "html_escape").symbolize_keys
      options[:glossary] = options.delete(:glossary_id) if options.key?(:glossary_id)
      options
    end

    # The Free API endpoint doesn’t expose glossaries via DeepL.glossaries.list,
    # so if no API-backed glossary is found, fall back to the first ID from i18n-config.yml.
    def options_with_glossary(options, source_locale, target_locale)
      configured = @i18n_tasks.translation_config[:deepl_glossary_ids]
      gid = find_glossary(source_locale, target_locale)&.id || configured&.first
      return options unless gid

      {glossary: gid}.merge(options)
    end

    def all_ready_glossaries
      @all_ready_glossaries ||= deepl_client.list_glossaries
    end

    def find_glossary(source_locale, target_locale)
      config_glossary_ids = @i18n_tasks.translation_config[:deepl_glossary_ids]
      return unless config_glossary_ids

      all_ready_glossaries.find do |glossary|
        glossary.ready \
          && glossary.source_lang.casecmp?(source_locale.split("-").first) \
          && glossary.target_lang.casecmp?(target_locale.split("-").first) \
          && config_glossary_ids.include?(glossary.id)
      end
    end
  end
end
