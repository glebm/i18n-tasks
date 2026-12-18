# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/translators/yandex_translator"

RSpec.describe I18n::Tasks::Translators::YandexTranslator do
  include CaptureStd

  before { I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.clear }

  it "warns once that the backend is deprecated, naming other backends" do
    err = capture_stderr do
      described_class.new(I18n::Tasks::BaseTask.new)
      described_class.new(I18n::Tasks::BaseTask.new)
    end
    expect(err.scan("[DEPRECATED]").size).to eq 1
    expect(err).to include("[DEPRECATED] The yandex translation backend is deprecated and will be removed in the next " \
                           "major release.")
    expect(err).to include("Use another translation backend, such as deepl, google or openai.")
  end
end
