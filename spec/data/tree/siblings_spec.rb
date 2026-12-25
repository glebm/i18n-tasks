# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Tree siblings / forest" do
  context "Node" do
    it "::new with children" do
      children = I18n::Tasks::Data::Tree::Siblings.from_key_attr([["a", {value: 1}]])
      node = new_node(
        key: "fr",
        children: children
      )
      expect(node.to_siblings.first.children.parent.key).to eq "fr"
    end

    it "== (false by value)" do
      expect(build_node("a" => {"b" => {"c" => 1}})).not_to(
        eq(build_node("a" => {"b" => {"c" => 2}}))
      )
    end

    it "== (false by key)" do
      expect(build_node("a" => {"b" => {"c" => 1}})).not_to(
        eq(build_node("a" => {"b" => {"d" => 1}}))
      )
    end

    it "== (false by children)" do
      expect(build_node("a" => {"b" => {"c" => 1}})).not_to(
        eq(build_node("a" => {"b" => {"c" => 1}, "x" => 2}))
      )
    end

    it "== (true)" do
      expect(build_node("a" => {"b" => {"c" => 1}, "x" => 2})).not_to(
        eq(build_node("a" => {"b" => {"d" => 1}, "x" => 2}))
      )
    end
  end

  context "a tree" do
    let(:a_hash) { {"a" => 1, "b" => {"ba" => 1, "bb" => 2}} }

    it "::from_nested_hash" do
      a = build_tree(a_hash)
      expect(a.to_hash).to eq(a_hash)
    end

    it "::from_nested_hash builds each node once" do
      expect(I18n::Tasks::Data::Tree::Node).to receive(:new).exactly(4).times.and_call_original

      tree = build_tree(a: {b: {c: {d: 1}}})

      expect(tree.to_hash).to eq("a" => {"b" => {"c" => {"d" => 1}}})
      expect(tree["a.b.c"].parent).to equal(tree["a.b"])
    end

    it "#derive" do
      a = build_tree(a_hash)
      b = a.derive.append! build_tree(c: 1)

      # a was not modified
      expect(a.to_hash).to eq(a_hash)
      # but b was
      expect(b.to_hash).to eq(a_hash.merge("c" => 1))
    end

    it "#merge" do
      a = build_tree(a_hash)
      b_hash = {"b" => {"bc" => 1}, "c" => 1}
      expect(a.merge(build_tree(b_hash)).to_hash).to eq(a_hash.deep_merge(b_hash))
    end

    it "#merge does not modify self" do
      a = build_tree(a: 1)
      b = build_tree(a: 2)
      c = a.merge b
      expect(a["a"].value).to eq 1
      expect(c["a"].value).to eq 2
      expect(b["a"].value).to eq 2
    end

    it "#merge conflict value <- scope" do
      a = build_tree(a: 1)
      b = build_tree(a: {b: 1})
      expect { silence_stderr { a.merge(b) } }.not_to raise_error
      expect { a.merge(b) }.to output("rspec: [WARN] 'a' was a leaf, now has children (value <- scope conflict)\n").to_stderr
    end

    it "#merge! calls on_leaves_merge with the values of both leaves, at any level, and only for leaves" do
      a = build_tree("a" => 1, "b" => {"c" => 2, "d" => {"e" => 3}}, "f" => 4, "g" => {"h" => 5})
      b = build_tree("a" => 10, "b" => {"c" => 20, "d" => {"e" => 30}}, "g" => 6, "i" => 7)
      calls = []
      a.merge!(b, on_leaves_merge: ->(ours, other) { calls << [ours.full_key(root: true), ours.value, other.value] })
      expect(calls).to eq [["a", 1, 10], ["b.c", 2, 20], ["b.d.e", 3, 30]]
      expect(a.to_hash).to include("a" => 10, "b" => {"c" => 20, "d" => {"e" => 30}})
    end

    it "#merge! with adopt: true takes over the nodes that are new, and merges the others" do
      a = build_tree(a: {b: 1, c: 1})
      b = build_tree(a: {c: 2, d: {e: 3}}, f: 4)
      new_nodes = [b["a.d"], b["f"]]
      a.merge!(b, adopt: true)
      expect(a.to_hash).to eq("a" => {"b" => 1, "c" => 2, "d" => {"e" => 3}}, "f" => 4)
      expect([a["a.d"], a["f"]]).to match([be(new_nodes[0]), be(new_nodes[1])])
      expect(a.leaves.map(&:full_key)).to eq %w[a.b a.c a.d.e f]
    end

    it "#merge does not warn about conflict with Unicode CLDR category leaves" do
      a = build_tree(a: 1)
      b = build_tree(a: {zero: 0, one: 1, two: 2, few: 7, many: 88, other: "ok"})
      expect { a.merge(b) }.not_to output("rspec: [WARN] 'a' was a leaf, now has children (value <- scope conflict)\n").to_stderr
    end

    it "#merge warns about conflict with Unicode CLDR category internal nodes" do
      a = build_tree(a: 1)
      b = build_tree(a: {one: {foo: 1, bar: 2}})
      expect { a.merge(b) }.to output("rspec: [WARN] 'a' was a leaf, now has children (value <- scope conflict)\n").to_stderr
    end

    it "#set conflict value <- scope" do
      a = build_tree(a: 1)
      expect { silence_stderr { a.set("a.b", new_node(key: "b", value: 1)) } }.not_to raise_error
    end

    it "#intersect" do
      x = {a: 1, b: {ba: 1, bb: 2}}
      y = {b: {ba: 1, bc: 3}, c: 1}
      intersection = {"b" => {"ba" => 1}}
      a = build_tree(x)
      b = build_tree(y)
      expect(a.intersect_keys(b, root: true).to_hash).to eq(intersection)
    end

    it "#select_keys" do
      expect(build_tree(a: 1, b: 1).select_keys { |k, _node| k == "b" }.to_hash).to eq("b" => 1)
    end

    it "#append!" do
      expect(build_tree("a" => 1).append!(new_node(key: "b", value: 2)).to_hash).to eq("a" => 1, "b" => 2)
    end

    it "#set replace value" do
      expect(build_tree(a: {b: 1}).tap { |t| t["a.b"] = new_node(key: "b", value: 2) }.to_hash).to(
        eq("a" => {"b" => 2})
      )
    end

    describe "#to_hash after the tree changes" do
      let(:tree) { build_tree("en" => {"a" => {"b" => "x"}}).tap(&:to_hash) }

      it "reflects a changed leaf value" do
        tree["en.a.b"].value = "y"
        expect(tree.to_hash).to eq("en" => {"a" => {"b" => "y"}})
        expect(tree["en"].to_hash).to eq("en" => {"a" => {"b" => "y"}})
      end

      it "reflects a child added below the root" do
        tree["en.a"].children.set("c", new_node(key: "c", value: "z"))
        expect(tree.to_hash).to eq("en" => {"a" => {"b" => "x", "c" => "z"}})
      end

      it "reflects a child removed below the root" do
        tree["en.a"].children.remove!(tree["en.a.b"])
        expect(tree.to_hash).to eq("en" => {"a" => {}})
      end

      it "is not affected by a caller mutating a returned hash" do
        tree.to_hash["en"]["a"]["b"] = "mutated"
        expect(tree.to_hash).to eq("en" => {"a" => {"b" => "x"}})
      end
    end

    it "#set get" do
      t = build_tree(a: {x: 1})
      node = new_node(key: "d", value: "e")
      t["a.b.c.#{node.key}"] = node
      expect(t["a.b.c.d"].value).to eq("e")
    end

    it "#get" do
      t = build_tree("a" => {"b" => {"c" => 1}, "d(e.f)" => {"g" => 2}})
      expect(t["a.b.c"].value).to eq(1)
      expect(t["a.d(e.f).g"].value).to eq(2)
      expect(t["a.b.c.d"]).to be_nil
      expect(t["a.x.c"]).to be_nil
      expect(t["x"]).to be_nil
    end

    it "#inspect" do
      expect(build_tree(a_hash).inspect).to eq "a: 1\nb\n  ba: 1\n  bb: 2"
      expect(build_tree({}).inspect).to eq "{∅}"
    end
  end
end
