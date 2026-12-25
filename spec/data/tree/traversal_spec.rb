# frozen_string_literal: true

require "spec_helper"

RSpec.describe I18n::Tasks::Data::Tree::Traversal do
  delegate :i18n_task, to: :TestCodebase

  let(:forest) do
    I18n::Tasks::Data::Tree::Siblings.from_nested_hash("en" => {"a" => {"b" => "B", "c" => "C"}, "d" => "D"})
  end

  describe "#grep_keys" do
    before do
      TestCodebase.setup fixtures_contents
    end

    after do
      TestCodebase.teardown
    end

    it "returns Siblings" do
      expect(i18n_task.data["en"].grep_keys(/key/)).to be_a(I18n::Tasks::Data::Tree::Siblings)
    end
  end

  describe "#select_nodes" do
    it "copies each selected node once" do
      tree = build_tree(a: {b: {c: {d: 1}}})
      expect(I18n::Tasks::Data::Tree::Node).to receive(:new).exactly(4).times.and_call_original

      selected = tree.select_nodes { true }

      expect(selected.to_hash).to eq("a" => {"b" => {"c" => {"d" => 1}}})
      expect(selected["a.b.c"].parent).to equal(selected["a.b"])
    end
  end

  describe "#set_each_value!" do
    it "keeps array, number and boolean values, even empty or false, when the pattern is a lone placeholder" do
      values = {"steps" => ["One", "Two"], "count" => 3, "enabled" => true, "disabled" => false, "none" => []}
      tree = build_tree("es" => values)

      tree.set_each_value!("%{value_or_default_or_human_key}")

      expect(tree.to_hash).to eq("es" => values)
    end

    it "still interpolates them into a longer pattern" do
      tree = build_tree("es" => {"steps" => ["One", "Two"]})

      tree.set_each_value!("TRME %{value}")

      expect(tree.to_hash).to eq("es" => {"steps" => 'TRME ["One", "Two"]'})
    end

    it "keeps placeholders in the interpolated values as they are" do
      tree = build_tree("es" => {"hint" => "Pulsa %{key} para %{human_key}"})

      tree.set_each_value!("TRME %{value}")

      expect(tree.to_hash).to eq("es" => {"hint" => "TRME Pulsa %{key} para %{human_key}"})
    end
  end

  it "walks a single node by levels" do
    expect(forest.first.levels.map { |level| level.map(&:key) }).to eq([%w[en], %w[a d], %w[b c]])
    expect(forest.first.to_nodes.map(&:key)).to eq(%w[en])
  end

  describe "#select_with_ancestors" do
    it "copies the nodes and their ancestors only" do
      leaf = forest.get("en.a.c")
      selected = forest.select_with_ancestors([leaf])
      expect(selected.to_hash).to eq("en" => {"a" => {"c" => "C"}})
      expect(selected.get("en.a.c")).not_to equal(leaf)
      expect(forest.to_hash).to eq("en" => {"a" => {"b" => "B", "c" => "C"}, "d" => "D"})
    end

    it "copies nothing for no nodes" do
      expect(forest.select_with_ancestors([])).to be_empty
    end
  end
end
