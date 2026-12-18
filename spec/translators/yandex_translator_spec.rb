# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/translators/yandex_translator"

RSpec.describe I18n::Tasks::Translators::YandexTranslator do
  include CaptureStd

  it "warns that the backend is deprecated, naming other backends" do
    err = capture_stderr { described_class.new(I18n::Tasks::BaseTask.new) }
    expect(err).to include("[DEPRECATED] The yandex translation backend is deprecated and will be removed in the next " \
                           "major release.")
    expect(err).to include("Use another translation backend, such as deepl, google or openai.")
  end
end
