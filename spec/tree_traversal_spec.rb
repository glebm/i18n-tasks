# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Data::Tree::Traversal" do
  let(:forest) do
    I18n::Tasks::Data::Tree::Siblings.from_nested_hash("en" => {"a" => {"b" => "B", "c" => "C"}, "d" => "D"})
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
