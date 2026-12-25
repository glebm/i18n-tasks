# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Deprecated Siblings adapters of the reports" do
  include CaptureStd

  let(:task) { I18n::Tasks::BaseTask.new }

  in_test_app(
    "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
    "config/locales/en.yml" => {"en" => {
      "same" => "OK", "only_en" => "Only", "hi" => "Hi %{name}", "unused" => "U", "reserved" => "%{scope}"
    }}.to_yaml,
    "config/locales/de.yml" => {"de" => {"same" => "OK", "hi" => "Hallo %{nom}", "reserved" => "%{scope}"}}.to_yaml,
    "app/views/index.html.slim" => "= t 'used.missing'\n= t 'same'\n= t 'hi'\n= t 'only_en'\n= t 'reserved'"
  )

  before { I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.clear }

  {
    "missing_keys" => [->(t) { t.missing_keys(locales: %w[en de]) },
      ->(t) { t.missing_locale_forest(locales: %w[en de]) }],
    "unused_keys" => [->(t) { t.unused_keys(locales: %w[en de], strict: true) },
      ->(t) { t.unused_locale_forest(locales: %w[en de], strict: true) }],
    "inconsistent_interpolations" => [->(t) { t.inconsistent_interpolations(locales: %w[en de], base_locale: "en") },
      ->(t) { t.inconsistent_interpolations_locale_forest(locales: %w[en de], base_locale: "en") }],
    "eq_base_keys" => [->(t) { t.eq_base_keys(locales: %w[de]) },
      ->(t) { t.eq_base_locale_forest(locales: %w[de]) }],
    "reserved_interpolations" => [->(t) { t.reserved_interpolations(locales: %w[en de]) },
      ->(t) { t.reserved_interpolations_locale_forest(locales: %w[en de]) }]
  }.each do |name, (deprecated, replacement)|
    it "#{name} warns once, naming its replacement, and returns what the replacement gives" do
      result = nil
      err = capture_stderr do
        result = deprecated.call(task)
        deprecated.call(task)
      end
      expect(err.scan("[DEPRECATED] #{name} is deprecated and will be removed in the next major release").size).to eq 1
      replacement_name = name.sub(/_keys\z/, "") + "_locale_forest"
      expect(err).to include("Use #{replacement_name} (")
      expect(err).to include("copy the template again")
      forest = replacement.call(task)
      expect(result).to be_a(I18n::Tasks::Data::Tree::Siblings)
      expect(forest).to be_a(I18n::Tasks::Data::LocaleForest)
      expect(result.to_hash).to be_present
      expect(result.to_hash).to eq forest.to_siblings.to_hash
      expect(result.key_names(root: true)).to eq forest.to_siblings.key_names(root: true)
      expect(result.leaves.count).to eq forest.key_count
    end
  end

  it "keeps the type the interpolation adapters set on their roots" do
    roots = []
    capture_stderr { roots = task.inconsistent_interpolations.to_a + task.reserved_interpolations.to_a }
    expect(roots.map(&:key)).to contain_exactly("de", "en", "de")
    expect(roots.map { |root| root.data[:type] }).to all(eq :inconsistent_interpolations)
  end
end
