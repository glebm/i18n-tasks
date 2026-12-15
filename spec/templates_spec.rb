# frozen_string_literal: true

require "spec_helper"

# The generated spec/i18n_spec.rb and test/i18n_test.rb use the LocaleForest methods. Specs that apps copied from
# the older templates call the Siblings ones: both must find and count the same keys.
RSpec.describe "Generated i18n spec templates" do
  let(:task) { I18n::Tasks::BaseTask.new }
  let(:root) { File.expand_path("..", __dir__) }

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"used" => "U %{name}", "unused" => "X", "a.b" => "dotted"}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"used" => "U %{other}"}}.to_yaml,
      "app/a.rb" => %(t("used"); t("missing.key"); t("a.b"))
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  {
    "missing_locale_forest" => "missing_keys",
    "unused_locale_forest" => "unused_keys",
    "inconsistent_interpolations_locale_forest" => "inconsistent_interpolations"
  }.each do |method, old_method|
    it "calls #{method}, which counts the same keys as #{old_method} in the older templates" do
      %w[templates/rspec/i18n_spec.rb templates/minitest/i18n_test.rb].each do |template|
        source = File.read(File.join(root, template))
        expect(source).to include("i18n.#{method}\n").or include("i18n.#{method} }")
        expect(source).not_to match(/i18n\.#{old_method}\b/)
      end
      forest = task.public_send(method)
      expect(forest.key_count).to be_positive
      expect(forest.key_count).to eq task.public_send(old_method).leaves.count
      expect(forest.empty?).to eq task.public_send(old_method).empty?
    end
  end
end
