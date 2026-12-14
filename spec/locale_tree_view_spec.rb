# frozen_string_literal: true

require "spec_helper"

# `locale_tree_view` hands out the stored trees without copying them, so the commands that read through it
# must neither change them nor return nodes that share state with them.
RSpec.describe "Commands reading the stored locale trees" do
  let(:task) { I18n::Tasks::BaseTask.new }

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                  "data" => {"read" => %w[config/locales/all.yml]}}.to_yaml,
      "config/locales/all.yml" => {
        "en" => {"same" => "OK", "greet" => "Hi %{name}", "scoped" => "In %{scope}",
                 "items" => {"one" => "%{count} item", "other" => "%{count} items"},
                 "things" => {"one" => "%{count} thing", "other" => "%{count} things"}, "only_en" => "Only"},
        "de" => {"same" => "OK", "greet" => "Hallo %{nom}", "scoped" => "In %{scope}",
                 "items" => {"one" => "ein Element", "other" => "Elemente"},
                 "things" => {"other" => "%{count} Dinge"}},
        "en-GB" => {"same" => "OK"}
      }.to_yaml
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  # Every node of the stored trees, with its value, data and children. Reads the instance variables, so that taking
  # the snapshot creates no data hash and memoizes no key.
  def snapshot
    %w[en de].to_h do |locale|
      [locale, task.data[locale].nodes.map do |node|
        [node.object_id, node.walk_to_root.map(&:key).reverse, node.value.dup,
          node.instance_variable_get(:@data).dup, node.children&.map(&:object_id)]
      end]
    end
  end

  def change_everything!(result)
    result = result.to_siblings if result.is_a?(I18n::Tasks::Data::LocaleForest)
    result.nodes do |node|
      node.data[:changed] = true
      node.value = "changed" if node.leaf?
    end
  end

  it "leaves them unchanged, and returns nothing that shares state with them" do
    before = snapshot
    results = [
      task.eq_base_locale_forest, task.eq_base_keys, task.equal_values_keys("de", task.locale_tree_view("en")),
      task.inconsistent_interpolations_locale_forest, task.inconsistent_interpolations,
      task.reserved_interpolations_locale_forest, task.reserved_interpolations,
      task.missing_locale_forest(types: %i[diff]), task.missing_locale_forest(types: %i[plural]), task.missing_keys,
      task.missing_diff_keys("de")
    ]
    expect(results.map { |result| (result.try(:to_siblings) || result).leaves.count }).to all(be_positive)
    results.each { |result| change_everything!(result) }
    expect(snapshot).to eq(before)
  end

  it "missing keeps no keys on the stored nodes" do
    expect(task.missing_locale_forest(types: %i[diff plural]).key_count).to be_positive
    memoized = %w[en de].flat_map { |locale| task.data[locale].nodes.select { |node| node.instance_variable_get(:@full_key) } }
    expect(memoized.map { |node| node.walk_to_root.map(&:key).reverse.join(".") }).to be_empty
  end
end
