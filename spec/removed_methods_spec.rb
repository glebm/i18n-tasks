# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Removed methods that copied specs call" do
  let(:task) { I18n::Tasks::BaseTask.new }

  {
    "missing_keys" => "missing_locale_forest",
    "unused_keys" => "unused_locale_forest",
    "inconsistent_interpolations" => "inconsistent_interpolations_locale_forest"
  }.each do |name, replacement|
    it "#{name} fails, naming #{replacement} and the template" do
      message = /\A#{name} was removed in i18n-tasks 2\.0\..*copy the template again.*use #{replacement},.*UPGRADING\.md\z/
      expect(task).to respond_to(replacement)
      expect { task.public_send(name) }.to raise_error(I18n::Tasks::CommandError, message)
      expect { task.public_send(name, locales: %w[en]) }.to raise_error(I18n::Tasks::CommandError, message)
    end
  end
end
