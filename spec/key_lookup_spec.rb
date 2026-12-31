# frozen_string_literal: true

require "spec_helper"

RSpec.describe I18n::Tasks::KeyLookup do
  let(:lookup) { described_class.new(stored: build_tree(stored), external: build_tree(external)) }
  let(:stored) { {} }
  let(:external) { {} }

  def resolve(*keys) = lookup.resolve(keys.map { |key| I18n::Tasks::KeyPath.parse(key) })

  def steps(*keys) = resolve(*keys).steps.map(&:to_s)

  describe "#resolve" do
    let(:stored) do
      {
        "text" => "Text",
        "section" => {"title" => "Title", "sub" => {"x" => "X"}},
        "link" => :text,
        "alias" => :section,
        "mid" => :alias,
        "deep" => {"link" => :"mid.sub"},
        "dead" => :nowhere,
        "own" => :own,
        "longer" => :"longer.x",
        "empty" => :"",
        "via" => {"a" => :other, "b" => "B"},
        "other" => :"via.b"
      }
    end

    it "finds the first candidate that has a value" do
      expect(steps("nope", "text", "section.title")).to eq %w[text]
      expect(resolve("nope")).to have_attributes(found: false, steps: [], target: nil)
    end

    it "follows references, also in the middle of a key and through each other" do
      expect(steps("link")).to eq %w[link text]
      expect(steps("alias.title")).to eq %w[alias section.title]
      expect(steps("mid.title")).to eq %w[mid alias section.title]
      expect(steps("deep.link.x")).to eq %w[deep.link mid alias section.sub.x]
      expect(steps("via.a")).to eq %w[via.a other via.b]
    end

    it "gives the key that a reference without a value leads to" do
      expect(resolve("dead")).to have_attributes(found: false, target: I18n::Tasks::KeyPath["nowhere"], ref_info: %w[dead nowhere])
      expect(resolve("mid.text")).to have_attributes(
        found: false, target: I18n::Tasks::KeyPath["section", "text"], ref_info: %w[mid section]
      )
      expect(resolve("deep.link.y").ref_info).to eq %w[deep.link section.sub]
    end

    it "uses a later candidate when the first one leads nowhere" do
      expect(steps("dead", "text")).to eq %w[text]
    end

    it "stops at references that go in a circle or are empty" do
      %w[own own.x longer empty].each { |key| expect(resolve(key)).to have_attributes(found: false, broken: true) }
    end

    context "with external data" do
      let(:external) { {"nowhere" => "External", "gem_link" => :text, "gem_section" => {"x" => "X"}} }

      it "finds the keys there, and gives only the locale's own keys as steps" do
        expect(resolve("dead")).to have_attributes(found: true, steps: [I18n::Tasks::KeyPath["dead"]])
        expect(resolve("gem_section.x")).to have_attributes(found: true, steps: [])
        expect(steps("gem_link")).to eq %w[text]
      end
    end
  end
end
