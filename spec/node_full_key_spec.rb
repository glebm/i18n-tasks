# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Data::Tree::Node#full_key" do
  let(:forest) { I18n::Tasks::Data::Tree::Siblings.from_nested_hash("en" => {"common" => {"save" => "Save"}}) }
  let(:save) { forest.get("en.common.save") }

  it "includes the root key unless root: false" do
    expect(save.full_key).to eq "en.common.save"
    expect(save.full_key(root: false)).to eq "common.save"
    expect(forest.first.full_key(root: false)).to eq "en"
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
