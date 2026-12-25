# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Deprecated methods" do
  include CaptureStd

  let(:task) { I18n::Tasks::BaseTask.new }

  in_test_app(
    "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
    "config/locales/en.yml" => {"en" => {"same" => "OK", "only_en" => "Only"}, "en-GB" => {"same" => "GB"}}.to_yaml,
    "config/locales/de.yml" => {"de" => {"same" => "OK", "only_de" => "Nur"}}.to_yaml,
    # Read only when asked for: a locale without keys
    "config/locales/fr.yml" => "fr:
",
    "app/views/index.html.slim" => "= t 'used.missing'"
  )

  before { I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.clear }

  {
    "missing_diff_forest" => [->(t) { t.missing_diff_forest(%w[en de]) },
      ->(t) { t.missing_diff_locale_forest(%w[en de]).to_siblings }],
    "prunable_keys" => [->(t) { t.prunable_keys(base_locale: "en", locales: %w[de]) },
      ->(t) { t.prunable_locale_forest(base_locale: "en", locales: %w[de]).to_siblings }],
    "missing_used_forest" => [->(t) { t.missing_used_forest(%w[de]) },
      ->(t) { t.missing_used_locale_forest(%w[de]).to_siblings }],
    "missing_plural_forest" => [->(t) { t.missing_plural_forest(%w[de]) },
      ->(t) { t.missing_plural_locale_forest(%w[de]).to_siblings }],
    "missing_diff_tree" => [->(t) { t.missing_diff_tree("de") },
      ->(t) { I18n::Tasks::Data::LocaleForest.new("de" => t.missing_diff_keys("de")).to_siblings }],
    "missing_used_tree" => [->(t) { t.missing_used_tree("de") },
      ->(t) { I18n::Tasks::Data::LocaleForest.new("de" => t.missing_used_keys("de")).to_siblings }],
    "missing_used_tree with used:" => [->(t) { t.missing_used_tree("de", used: t.used_tree(strict: true)) },
      lambda { |t|
        used = t.used_tree(strict: true)
        keys = t.missing_used_keys("de", I18n::Tasks::Data::LocaleForest.detach(used.get("used").children))
        I18n::Tasks::Data::LocaleForest.new("de" => keys).to_siblings
      }],
    # fr has a file without keys, and ja no file: both are kept as empty locale roots
    "data_forest" => [->(t) { t.data_forest(%w[en de fr ja]) },
      ->(t) { t.locale_forest_copy(%w[en de fr ja]).to_siblings(keep_empty: true) }],
    "equal_values_tree" => [->(t) { t.equal_values_tree("de") },
      ->(t) { I18n::Tasks::Data::LocaleForest.new("de" => t.equal_values_keys("de", t.locale_tree_view("en"))).to_siblings }]
  }.each do |name, (deprecated, replacement)|
    it "#{name} warns once, naming its replacement, and returns what the replacement gives" do
      result = nil
      err = capture_stderr do
        result = deprecated.call(task)
        deprecated.call(task)
      end
      expect(err.scan("[DEPRECATED] #{name.split.first} is deprecated and will be removed in the next major release").size).to eq 1
      expect(err).to include("Use ")
      expect(result.to_hash).to eq replacement.call(task).to_hash
      expect(result.map(&:key)).to eq replacement.call(task).map(&:key)
      expect(result.to_hash).to be_present unless name == "missing_plural_forest"
      # The replacements' keys keep the locale, as the deprecated methods' do
      expect(result.key_names(root: true)).to eq replacement.call(task).key_names(root: true)
    end
  end

  it "locale_key_missing? warns once, naming its replacement, and returns what it did" do
    results = nil
    err = capture_stderr do
      results = [%w[de same], %w[de only_en], %w[en used.missing]].map { |l, k| task.locale_key_missing?(l, k) }
      task.locale_key_missing?("de", "same")
    end
    expect(err.scan("[DEPRECATED] locale_key_missing? is deprecated").size).to eq 1
    expect(err).to include("Use `!key_value?(key, locale)")
    expect(results).to eq [false, true, true]
  end

  it "plural_nodes warns once, naming its replacement, and gives the groups each_plural_group does" do
    tree = I18n::Tasks::Data::Tree::Siblings.from_nested_hash("en" => {"cats" => {"one" => "a", "other" => "b"}, "x" => "y"})
    nodes = nil
    err = capture_stderr { nodes = task.plural_nodes(tree).to_a }
    groups = []
    task.each_plural_group(tree) { |path, node| groups << [path.to_s, node] }
    expect(err.scan("[DEPRECATED] plural_nodes is deprecated").size).to eq 1
    expect(err).to include("Use each_plural_group(tree)")
    expect(groups).to eq [["en.cats", nodes.first]]
    expect(nodes.size).to eq 1
  end

  it "missing_used_keys keeps used_key_missing? private" do
    expect(task.respond_to?(:used_key_missing?)).to be false
  end
end
