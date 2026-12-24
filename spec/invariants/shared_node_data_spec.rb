# frozen_string_literal: true

require "spec_helper"

# The leaves read from a file hold one Hash with the file's path and locale together. A Hash for each of them was one of
# the largest costs per node. `Node#data` gives a node its own, so code that only reads stored nodes uses `peek_data`.
RSpec.describe "Data shared by the stored nodes of a file" do
  let(:task) { I18n::Tasks::BaseTask.new }

  in_test_app(
    "config/i18n-tasks.yml" => {
      "base_locale" => "en", "locales" => %w[en de],
      "data" => {"read" => %w[config/locales/%{locale}.yml config/locales/more.%{locale}.yml]}
    }.to_yaml,
    "config/locales/en.yml" => {"en" => {"a" => "A", "ref" => :a, "items" => {"one" => "Item", "other" => "Items"}}}.to_yaml,
    "config/locales/more.en.yml" => {"en" => {"b" => "B", "c" => {"d" => "%{x}", "e" => "E"}}}.to_yaml,
    "config/locales/de.yml" => {"de" => {"a" => "A", "items" => {"one" => "DE", "other" => "DE"}}}.to_yaml,
    "config/locales/more.de.yml" => {"de" => {"c" => {"d" => "%{y}", "e" => "E"}}}.to_yaml,
    "app/models/x.rb" => "t('ref'); t('used.missing'); t('items', count: 2)"
  )

  def data_hashes(locale)
    task.data[locale].leaves.map(&:peek_data).uniq(&:object_id)
  end

  {
    "missing" => ->(task) { task.missing_locale_forest },
    "unused" => ->(task) { task.unused_locale_forest },
    "eq-base" => ->(task) { task.eq_base_locale_forest },
    "check-consistent-interpolations" => ->(task) { task.inconsistent_interpolations_locale_forest },
    "check-normalized" => ->(task) { task.non_normalized_paths },
    "data, printed as a table" => ->(task) { I18n::Tasks::Reports::Terminal.new(task).show_tree(task.data_view.to_siblings) },
    "a copy to change, as mv makes" => ->(task) { task.locale_forest_copy.keys { |_locale, _path, node| node.data[:x] = 1 } }
  }.each do |name, run|
    it "is one Hash per file after #{name}" do
      capture_stdout { run.call(task) }
      expect(data_hashes("en")).to contain_exactly(
        {path: "config/locales/en.yml", locale: "en"}, {path: "config/locales/more.en.yml", locale: "en"}
      )
      expect(data_hashes("de").size).to eq 2
    end
  end

  # A write drops the stored trees, so these look at the nodes that were written
  it "is one Hash per file in the tree that normalize writes" do
    tree = task.data["en"]
    task.normalize_store!(locales: "en")
    expect(tree.leaves.map(&:peek_data).uniq(&:object_id).size).to eq 2
  end

  it "is one Hash per file in the forest that mv writes" do
    forest = task.locale_forest_copy
    nodes = forest.keys.map { |_locale, _path, node| node }
    task.write_locale_forest!(forest)
    expect(nodes.map(&:peek_data).uniq(&:object_id).size).to eq 4
  end

  it "is copied for a node whose data is changed" do
    a, b = task.data["en"]["en.c.d"], task.data["en"]["en.c.e"]
    a.data[:note] = "changed"
    expect(a.data).to eq(path: "config/locales/more.en.yml", locale: "en", note: "changed")
    expect(b.data).to eq(path: "config/locales/more.en.yml", locale: "en")
  end
end
