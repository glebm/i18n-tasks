# frozen_string_literal: true

require "i18n/tasks/translators/base_translator"
require "i18n/tasks/translators/unchanged_interpolations"

module I18n::Tasks::Translators
  # Translates with a project's own class, named in `translation.backend`. See "Your own backend" in the README.
  #
  # What the class receives and returns is public API. {BaseTranslator} is not, so the class does not inherit from it.
  class CustomTranslator < BaseTranslator
    include UnchangedInterpolations

    # max keys per call, unless the backend has a `batch_size`
    BATCH_SIZE = 50

    # @param [I18n::Tasks::BaseTask] i18n_tasks
    # @param [String] class_name
    def initialize(i18n_tasks, class_name)
      super(i18n_tasks)
      klass = backend_class(class_name)
      # A class without settings needs no `initialize`
      @backend = klass.instance_method(:initialize).arity.zero? ? klass.new : klass.new(i18n_tasks.translation_config)
    end

    protected

    # @return [Array<[String, String]>] key and text
    def to_values(list, opts)
      texts_with_keys(list, opts)
    end

    def translate_values(keys_and_texts, from:, to:, html:)
      return [] if keys_and_texts.empty?

      keys, texts = keys_and_texts.transpose
      # Copies: the texts are the ones of the base locale, which the next locale is translated from too
      result = @backend.translate(texts.map(&:dup), from: from, to: to, html: html, keys: keys)
      unless result.is_a?(Array) && result.all?(String)
        fail ::I18n::Tasks::CommandError, "#{@backend.class}#translate must return an Array of Strings"
      end

      @progress_bar.progress += texts.size
      result.map { |text| to_utf8(text) }
    end

    def options_for_translate_values(**options)
      options
    end

    def options_for_html
      {html: true}
    end

    def options_for_plain
      {html: false}
    end

    def translation_batches(list, _options)
      list.each_slice(@backend.respond_to?(:batch_size) ? @backend.batch_size : BATCH_SIZE).to_a
    end

    def no_results_error_message
      "#{@backend.class} returned no results"
    end

    private

    # The body of a `Net::HTTP` response is binary, and would be written to the locale file as base64.
    def to_utf8(text)
      text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
      text = text.encode(Encoding::UTF_8)
      return text if text.valid_encoding?

      fail ::I18n::Tasks::CommandError, "#{@backend.class}#translate returned text that is not valid UTF-8"
    end

    def backend_class(name)
      klass = ActiveSupport::Inflector.safe_constantize(name)
      return klass if klass.is_a?(Class) && klass.public_method_defined?(:translate)

      fail ::I18n::Tasks::CommandError, I18n.t("i18n_tasks.cmd.errors.invalid_custom_backend", class_name: name)
    end
  end
end
