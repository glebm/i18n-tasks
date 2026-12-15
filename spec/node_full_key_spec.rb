# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Data::Tree::Node#full_key" do
  let(:forest) { I18n::Tasks::Data::Tree::Siblings.from_nested_hash("en" => {"common" => {"save" => "Save"}}) }
  let(:save) { forest.get("en.common.save") }

  it "includes the root key unless root: false" do
    expect(save.full_key).to eq "en.common.save"
    expect(save.full_key(root: false)).to eq "common.save"
    expect(forest.first.full_key(root: false)).to eq "en"
    expect(forest.get("en.common").full_key(root: false)).to eq "common"
  end

  it "keeps a blank segment and a dot in a segment as they are" do
    tree = I18n::Tasks::Data::Tree::Siblings.from_nested_hash("en" => {"a" => {"" => "blank", "c.d" => "dotted"}})
    blank, dotted = tree.first.children.first.children.to_a
    expect([blank.full_key, dotted.full_key]).to eq ["en.a.", "en.a.c.d"]
    expect([blank.full_key(root: false), dotted.full_key(root: false)]).to eq ["a.", "a.c.d"]
  end

  it "returns a new UTF-8 String each time" do
    root = I18n::Tasks::Data::Tree::Siblings.from_nested_hash(1 => {2 => "x"}).first
    expect(root.full_key).to eq "1"
    expect(root.full_key.encoding).to eq Encoding::UTF_8
    expect(root.children.first.full_key(root: false).encoding).to eq Encoding::UTF_8
    expect(root.full_key).not_to equal root.full_key
  end

  it "keeps nothing on the node or its ancestors" do
    save.full_key
    save.full_key(root: false)
    save.walk_to_root { |node| expect(node).to keep_nothing_derived }
  end

  it "follows the node when an ancestor moves" do
    expect(save.full_key).to eq "en.common.save"
    common = forest.get("en.common")
    tree = I18n::Tasks::Data::Tree::Siblings.new(nodes: [common]).tap { |s| s.adopt!(nil) }
    I18n::Tasks::Data::Tree::Node.new(key: "de").tap { |root| root.children = tree.adopt!(root) }
    expect(save.full_key).to eq "de.common.save"
  end
end
