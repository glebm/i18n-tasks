# frozen_string_literal: true

require "spec_helper"

# A stored tree node keeps only its own state (StoredTrees::NODE_STATE). Computing a full key, walking key paths or
# running a command must not leave anything derived on it.
RSpec.describe "State kept on the stored tree nodes" do
  let(:task) { I18n::Tasks::BaseTask.new }

  describe "Node#full_key" do
    let(:forest) { I18n::Tasks::Data::Tree::Siblings.from_nested_hash("en" => {"common" => {"save" => "Save"}}) }
    let(:save) { forest.get("en.common.save") }

    it "keeps nothing on the node or its ancestors" do
      save.full_key
      save.full_key(root: false)
      save.walk_to_root { |node| expect(node).to keep_nothing_derived }
    end
  end

  describe "Traversal#key_paths" do
    let(:tree) do
      I18n::Tasks::Data::Tree::Siblings.from_nested_hash("a.b" => "dotted", "a" => {"b" => "nested", "" => "blank"})
    end

    it "keeps no key on the nodes" do
      tree.key_paths { |_path, _node| nil }
      tree.nodes { |node| expect(node).to keep_nothing_derived }
    end
  end

  describe "missing, with all locales in one file" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                  "data" => {"read" => %w[config/locales/all.yml]}}.to_yaml,
      "config/locales/all.yml" => {
        "en" => {"items" => {"one" => "%{count} item", "other" => "%{count} items"}, "only_en" => "Only"},
        "de" => {"items" => {"one" => "ein Element"}}
      }.to_yaml
    )

    it "keeps no keys on the stored nodes" do
      expect(task.missing_locale_forest(types: %i[diff plural]).key_count).to be_positive
      %w[en de].each { |locale| task.data[locale].nodes { |node| expect(node).to keep_nothing_derived } }
    end
  end

  describe "eq-base, the interpolation checks, missing and unused, with blank and dotted keys" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en", "locales" => %w[en de],
        "ignore_eq_base" => {"all" => ["ignored.*"]},
        "ignore_inconsistent_interpolations" => ["ignored.*"]
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => {"same" => "Same", "var" => "%{x}"}, "ignored" => {"x" => "X"}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a" => {"same" => "Same", "var" => "%{y}"}, "ignored" => {"x" => "X"}}}.to_yaml,
      "app/a.rb" => "t(\"a.same\")\nt(\"ignored.\#{x}\")"
    )

    def keys(forest)
      forest.keys.map { |locale, path, _| "#{locale}.#{path}" }
    end

    def expect_no_key_on_stored_nodes
      %w[en de].each do |locale|
        task.data[locale].nodes { |node| expect(node).to keep_nothing_derived }
      end
    end

    it "eq-base and check-consistent-interpolations keep no key on the stored nodes" do
      expect(keys(task.eq_base_locale_forest)).to eq ["de.a.same"]
      expect(keys(task.inconsistent_interpolations_locale_forest)).to eq ["de.a.var"]
      expect_no_key_on_stored_nodes
    end

    it "missing keeps no key on the stored nodes" do
      expect(keys(task.missing_locale_forest)).to eq []
      expect_no_key_on_stored_nodes
    end

    it "unused keeps no key on the stored nodes" do
      expect(keys(task.unused_locale_forest(strict: true))).to contain_exactly("en.a.var", "en.ignored.x", "de.a.var", "de.ignored.x")
      expect(keys(task.unused_locale_forest(strict: false))).to contain_exactly("en.a.var", "de.a.var")
      expect_no_key_on_stored_nodes
    end
  end
end
