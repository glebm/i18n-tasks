# frozen_string_literal: true

require "spec_helper"
require "set"

RSpec.describe "KeyPath" do
  let(:key_path) { I18n::Tasks::KeyPath }
  let(:siblings) { I18n::Tasks::Data::Tree::Siblings }

  describe "value object" do
    it "parses dotted keys with split_key (parsing only at the edges)" do
      expect(key_path.parse("a.b.c").segments).to eq %w[a b c]
      expect(key_path.parse("a.(b.c)").segments).to eq %w[a (b.c)]
      expect(key_path.parse(:"a.b").segments).to eq %w[a b]
    end

    it "keeps segments verbatim when built from segments" do
      expect(key_path["en", "a.b"].segments).to eq ["en", "a.b"]
      expect(key_path["en", :a].segments).to eq %w[en a]
      expect(key_path.new(%w[x y])).to eq key_path["x", "y"]
    end

    it "is frozen, as are its segments" do
      path = key_path.parse("a.b")
      expect(path).to be_frozen
      expect(path.segments).to be_frozen
      expect(path.segments).to all(be_frozen)
    end

    it "has value equality and works as a Hash key and in a Set" do
      a = key_path.parse("en.a.b")
      b = key_path["en", "a", "b"]
      expect(a).to eq b
      expect(a).to eql b
      expect(a.hash).to eq b.hash
      expect({a => 1}[b]).to eq 1
      expect(Set[a]).to include(b)
      expect(key_path["en", "a.b"]).not_to eq a
      expect(a).not_to eq "en.a.b"
    end

    it "navigates" do
      path = key_path["en", "a", "b"]
      expect(path.size).to eq 3
      expect(path.first).to eq "en"
      expect(path.last).to eq "b"
      expect(path.parent).to eq key_path["en", "a"]
      expect(key_path::EMPTY.parent).to be_nil
      expect(path.child("c.d")).to eq key_path["en", "a", "b", "c.d"]
      expect(path + key_path["c"]).to eq key_path["en", "a", "b", "c"]
      expect(path + %w[c]).to eq key_path["en", "a", "b", "c"]
      expect(path.drop(1)).to eq key_path["a", "b"]
      expect(path[1..]).to eq key_path["a", "b"]
      expect(path[0]).to eq "en"
      expect(path.ancestors.to_a).to eq [key_path["en", "a"], key_path["en"]]
      expect(key_path::EMPTY).to be_empty
    end

    it "#start_with? compares whole segments" do
      path = key_path["a", "bc"]
      expect(path.start_with?(key_path["a"])).to be true
      expect(path.start_with?(key_path["a", "b"])).to be false
      expect(path.start_with?(path)).to be true
      expect(path.start_with?(key_path::EMPTY)).to be true
    end

    it "#to_s joins with dots (lossy, display and pattern matching only)" do
      expect(key_path["en", "a.b"].to_s).to eq "en.a.b"
      expect(key_path["en", "a.b"].inspect).to eq 'KeyPath["en", "a.b"]'
    end

    it "sorts segment-wise" do
      expect([key_path["b"], key_path["a", "z"], key_path["a"]].sort).to eq [key_path["a"], key_path["a", "z"], key_path["b"]]
    end
  end

  describe "with a tree" do
    let(:forest) { siblings.from_nested_hash("en" => {"a.b" => "dotted", "a" => {"b" => "nested"}}) }

    it "round-trips a key segment that contains a dot" do
      paths = forest.key_paths(root: true).map { |path, _node| path }
      expect(paths).to contain_exactly(key_path["en", "a.b"], key_path["en", "a", "b"])
      expect(paths.map { |path| forest[path].value }).to contain_exactly("dotted", "nested")
      # whereas the dotted string API is ambiguous:
      expect(forest.key_names(root: true)).to eq %w[en.a.b en.a.b]
    end

    it "Node#key_path" do
      node = forest.get(key_path["en", "a.b"])
      expect(node.key_path).to eq key_path["en", "a.b"]
      expect(node.key_path(root: false)).to eq key_path["a.b"]
    end

    it "Siblings#dig accepts a KeyPath" do
      expect(forest.dig(key_path["en", "a.b"]).value).to eq "dotted"
      expect(forest.dig("en", "a.b").value).to eq "dotted"
      expect(forest.dig(key_path::EMPTY)).to be_nil
    end

    it "Siblings#set with a KeyPath does not split segments" do
      tree = siblings.new
      tree[key_path["en", "x.y"]] = I18n::Tasks::Data::Tree::Node.new(key: "x.y", value: 1)
      tree["en.x.z"] = I18n::Tasks::Data::Tree::Node.new(key: "z", value: 2)
      expect(tree.to_hash).to eq("en" => {"x.y" => 1, "x" => {"z" => 2}})
      expect(tree[key_path["en", "x.y"]].value).to eq 1
    end

    it "mv_key! keeps dotted segments of moved nodes' siblings intact" do
      tree = siblings.from_nested_hash("en" => {"a.b" => "dotted", "c" => "x", "r" => :c})
      tree.mv_key!(/\Ac\z/, "d.e", root: false)
      expect(tree.to_hash).to eq("en" => {"a.b" => "dotted", "d" => {"e" => "x"}, "r" => :"d.e"})
    end
  end
end
