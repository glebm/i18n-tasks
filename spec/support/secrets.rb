# frozen_string_literal: true

# Keeps keys from the environment out of spec output. CI sets GOOGLE_TRANSLATE_API_KEY, and `i18n-tasks config`
# prints the translation keys: a failure message holding one would end up in the CI log and the uploaded test results.
module Secrets
  # The environment variables the commands read keys from.
  TRANSLATION_ENV = %w[DEEPL_AUTH_KEY DEEPL_HOST DEEPL_VERSION DEEPL_SERVER_URL GOOGLE_TRANSLATE_API_KEY OPENAI_API_KEY OPENAI_MODEL
    WATSONX_API_KEY WATSONX_MODEL WATSONX_PROJECT_ID YANDEX_API_KEY].freeze

  # The values of the environment variables named like a key, token, secret or password, as the specs started.
  # Longest first, so that a value holding another is masked whole.
  VALUES = ENV.select { |name, _| name.match?(/KEY|TOKEN|SECRET|PASSWORD/) }.values.reject { |v| v.size < 4 }
    .sort_by { |v| -v.size }.freeze

  module_function

  # Runs the block without the translation environment variables, and restores them as they were, removing any the
  # block set.
  def without_translation_env
    saved = TRANSLATION_ENV.to_h { |name| [name, ENV.delete(name)] }
    yield
  ensure
    saved&.each { |name, value| value ? ENV[name] = value : ENV.delete(name) }
  end

  # Matches the raw values only: a value that YAML or #inspect quotes or escapes would not be masked. Translation API
  # keys hold letters, digits, `-` and `_` only.
  # @return [String] the text with every value in VALUES replaced
  def mask(text)
    VALUES.reduce(text) { |result, secret| result.gsub(secret, "<secret>") }
  end
end
