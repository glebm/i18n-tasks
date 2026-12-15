# frozen_string_literal: true

require "spec_helper"
require "set"

RSpec.describe "KeyPath" do
  let(:key_path) { I18n::Tasks::KeyPath }
  let(:siblings) { I18n::Tasks::Data::Tree::Siblings }

  describe "value object" do
    it "parses dotted keys with split_key" do
      expect(key_path.parse("a.b.c").segments).to eq %w[a b c]
      expect(key_path.parse("a.(b.c)").segments).to eq %w[a (b.c)]
      expect(key_path.parse(:"a.b").segments).to eq %w[a b]
    end

    it "parses key names with a blank last segment, as the keys format prints them" do
      expect(key_path.parse_key_name("en.nested.").segments).to eq ["en", "nested", ""]
      expect(key_path.parse_key_name("en.").segments).to eq ["en", ""]
      expect(key_path.parse_key_name("en.a..b").segments).to eq ["en", "a", "", "b"]
      expect(key_path.parse_key_name("en.a").segments).to eq %w[en a]
    end

    it "keeps segments verbatim when built from segments" do
      expect(key_path["en", "a.b"].segments).to eq ["en", "a.b"]
      expect(key_path["a", ""].segments).to eq ["a", ""]
      expect(key_path["en", :a].segments).to eq %w[en a]
      expect(key_path[nil].segments).to eq [nil]
    end

    it "is frozen, as are its segments" do
      path = key_path.parse("a.b")
      expect(path).to be_frozen
      expect(path.segments).to be_frozen
      expect(path.segments).to all(be_frozen)
    end

    it "has value equality and works as a Hash key and in a Set" do
      a = key_path.parse("a.b")
      b = key_path["a", "b"]
      expect(a).to eq b
      expect(a).to eql b
      expect({a => 1}[b]).to eq 1
      expect(Set[a]).to include(b)
      expect(key_path["a.b"]).not_to eq a
      expect(key_path["a", ""]).not_to eq key_path["a"]
      expect(a).not_to eq "a.b"
    end

    it "navigates" do
      path = key_path["a", "b", "c"]
      expect(path.size).to eq 3
      expect(path.first).to eq "a"
      expect(path.last).to eq "c"
      expect(path.parent).to eq key_path["a", "b"]
      expect(key_path::EMPTY.parent).to be_nil
      expect(path.child("d.e")).to eq key_path["a", "b", "c", "d.e"]
      expect(path.drop(1)).to eq key_path["b", "c"]
      expect(path.ancestors.to_a).to eq [key_path["a", "b"], key_path["a"]]
      expect(key_path::EMPTY).to be_empty
    end

    it "#to_s joins with dots (lossy: display and key patterns only)" do
      expect(key_path["a.b"].to_s).to eq "a.b"
      expect(key_path["a", "b"].to_s).to eq "a.b"
      expect(key_path["a", ""].to_s).to eq "a."
      expect(key_path["a.b"].inspect).to eq 'KeyPath["a.b"]'
    end

    it "sorts segment-wise" do
      expect([key_path["b"], key_path["a", "z"], key_path["a"]].sort)
        .to eq [key_path["a"], key_path["a", "z"], key_path["b"]]
    end
  end

  describe "Traversal#key_paths" do
    let(:tree) { siblings.from_nested_hash("a.b" => "dotted", "a" => {"b" => "nested", "" => "blank"}) }

    it "round-trips blank and dotted segments" do
      paths = tree.key_paths.map { |path, _node| path }
      expect(paths).to eq [key_path["a.b"], key_path["a", "b"], key_path["a", ""]]
      expect(paths.map { |path| tree.dig(*path).value }).to eq %w[dotted nested blank]
      # whereas the dotted keys are ambiguous:
      expect(tree.key_names(root: true)).to eq %w[a.b a.b a.]
    end

    it "starts the paths with the prefix" do
      expect(tree.key_paths(prefix: key_path["en"]).first.first).to eq key_path["en", "a.b"]
    end

    it "keeps no key on the nodes" do
      tree.key_paths { |_path, _node| nil }
      tree.nodes { |node| expect(node.instance_variable_get(:@full_key)).to be_nil }
    end

    it "#select_key_paths copies the selected leaves and their ancestors" do
      selected = tree.select_key_paths { |path, _node| path.last == "" }
      expect(selected.to_hash).to eq("a" => {"" => "blank"})
      expect(selected.parent).to be_nil
    end
  end
end
