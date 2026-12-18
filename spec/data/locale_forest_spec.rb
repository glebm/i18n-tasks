# frozen_string_literal: true

require "spec_helper"

RSpec.describe "LocaleForest" do
  let(:described_class) { I18n::Tasks::Data::LocaleForest }
  let(:forest) do
    described_class.new(
      "en" => key_tree("common" => {"save" => "Save", "cancel" => "Cancel"}, "title" => "Title"),
      "de" => key_tree("common" => {"save" => "Speichern"})
    )
  end

  def key_tree(hash)
    I18n::Tasks::Data::Tree::Siblings.from_nested_hash(hash)
  end

  describe "#[] and #[]=" do
    it "returns the key tree of a locale, whose keys do not include the locale" do
      expect(forest["en"].get("common.save").value).to eq "Save"
      expect(forest["en"].get("common.save").full_key).to eq "common.save"
      expect(forest[:de].get("common.save").value).to eq "Speichern"
      expect(forest["fr"]).to be_nil
    end

    it "rejects a tree that still hangs from a root node" do
      rooted = key_tree("en" => {"a" => "A"})
      expect { forest["en"] = rooted.first.children }.to raise_error(ArgumentError, /must not have a parent/)
      expect { forest["en"] = {"a" => "A"} }.to raise_error(ArgumentError, /expected a Siblings/)
    end
  end

  describe "#locales, #each_locale, #map_locales" do
    it "enumerates the locales and their trees" do
      expect(forest.locales).to eq %w[en de]
      expect(forest.each_locale.map { |locale, tree| [locale, tree.leaves.count] }).to eq [["en", 3], ["de", 1]]
    end

    it "maps the trees to a new forest" do
      mapped = forest.map_locales { |_locale, tree| tree.select_keys(root: true) { |key, _| key.start_with?("common.") } }
      expect(mapped.to_hash).to eq(
        "en" => {"common" => {"save" => "Save", "cancel" => "Cancel"}},
        "de" => {"common" => {"save" => "Speichern"}}
      )
      expect(forest["en"].get("title")).not_to be_nil
    end
  end

  describe "#keys" do
    it "yields the locale, the key without the locale, and the node" do
      expect(forest.keys.map { |locale, path, node| [locale, path.to_s, node.value] }).to eq [
        ["en", "common.save", "Save"],
        ["en", "common.cancel", "Cancel"],
        ["en", "title", "Title"],
        ["de", "common.save", "Speichern"]
      ]
      expect(forest.key_count).to eq 4
    end

    it "yields key paths that keep blank and dotted segments" do
      forest = described_class.new("en" => I18n::Tasks::Data::Tree::Siblings.from_nested_hash("a.b" => "dotted", "a" => {"b" => "nested", "" => "blank"}))
      paths = forest.keys.map { |_locale, path, _node| path }
      expect(paths).to eq [I18n::Tasks::KeyPath["a.b"], I18n::Tasks::KeyPath["a", "b"], I18n::Tasks::KeyPath["a", ""]]
      expect(paths.map { |path| forest["en"].dig(*path).value }).to eq %w[dotted nested blank]
    end
  end

  describe "#select_keys and #select_keys!" do
    it "filters by locale and key" do
      selected = forest.select_keys { |locale, path, _node| locale == "en" && path.last == "save" }
      expect(selected.to_hash).to eq("en" => {"common" => {"save" => "Save"}}, "de" => {})
      expect(forest.key_count).to eq 4

      forest.select_keys! { |_locale, path, _node| path == I18n::Tasks::KeyPath["title"] }
      expect(forest.to_hash).to eq("en" => {"title" => "Title"}, "de" => {})
    end
  end

  describe "#empty?" do
    it "is true when no locale has keys" do
      expect(described_class.new).to be_empty
      expect(described_class.new("en" => key_tree({}))).to be_empty
      expect(forest).not_to be_empty
    end
  end

  describe "#merge and #merge!" do
    it "merges per locale, from a forest or a hash" do
      other = described_class.new("de" => key_tree("title" => "Titel"), "fr" => key_tree("title" => "Titre"))
      merged = forest.merge(other)
      expect(merged.to_hash).to eq(
        "en" => {"common" => {"save" => "Save", "cancel" => "Cancel"}, "title" => "Title"},
        "de" => {"common" => {"save" => "Speichern"}, "title" => "Titel"},
        "fr" => {"title" => "Titre"}
      )
      expect(forest.locales).to eq %w[en de]
      expect(forest["de"].get("title")).to be_nil

      forest.merge!("fr" => key_tree("a" => "A"))
      expect(forest["fr"].to_hash).to eq("a" => "A")
    end
  end

  it "#merge! warns about a leaf that gets children with the locale in the key" do
    merged = described_class.new("de" => key_tree("x" => "a"))
    expect { merged.merge!("de" => key_tree("x" => {"y" => "b"})) }
      .to output(/'de\.x' was a leaf, now has children/).to_stderr
  end

  describe "adapters" do
    let(:siblings) do
      key_tree("en" => {"common" => {"save" => "Save"}}, "de" => {"common" => {"save" => "Speichern"}})
    end

    it ".from_siblings takes the roots as locales, detaching (and copying) their children" do
      converted = described_class.from_siblings(siblings)
      expect(converted.locales).to eq %w[en de]
      expect(converted["en"].parent).to be_nil
      expect(converted["en"].get("common.save").full_key).to eq "common.save"

      converted["en"].get("common.save").value = "changed"
      expect(siblings.get("en.common.save").value).to eq "Save"
    end

    it "#to_siblings puts the locales back as roots, dropping empty locales unless asked" do
      forest.merge!("fr" => key_tree({}))
      result = forest.to_siblings
      expect(result.map(&:key)).to eq %w[en de]
      expect(result.get("en.common.save").full_key).to eq "en.common.save"
      expect(result.get("de.common.save").root.key).to eq "de"
      expect(forest.to_siblings(keep_empty: true).map(&:key)).to eq %w[en de fr]
    end

    it "#to_siblings! puts the key trees under the locale roots without copying them, using up the forest" do
      save = forest["en"].get("common.save")
      expect(save.full_key).to eq "common.save"
      result = forest.to_siblings!
      expect(result.get("en.common.save")).to equal save
      expect(save.full_key).to eq "en.common.save"
      expect(forest.locales).to be_empty
    end

    it "round-trips" do
      expect(described_class.from_siblings(siblings).to_siblings.to_hash).to eq siblings.to_hash
    end

    it ".detach turns children of a node into a key tree" do
      detached = described_class.detach(siblings.get("en").children)
      expect(detached.parent).to be_nil
      expect(detached.key_names(root: true)).to eq %w[common.save]
      expect(described_class.detach(nil)).to be_empty
    end
  end

  describe "#mv_key!" do
    let(:forest) do
      described_class.new(
        "en" => key_tree("a" => {"b" => "B", "c" => "C"}, "ref" => :"a.b", "only" => "x"),
        "de" => key_tree("a" => {"c" => "DE C"}, "ref" => :"a.b"),
        "fr" => key_tree("only" => "y")
      )
    end

    def pattern(key_pattern)
      Object.new.extend(I18n::Tasks::KeyPatternMatching).compile_key_pattern(key_pattern)
    end

    it "moves the keys in every locale and updates the references to them in every locale" do
      results = forest.mv_key!(pattern("a.b"), "x.y")
      expect(results).to eq("a.b" => "x.y")
      expect(forest.to_hash).to eq(
        "en" => {"a" => {"c" => "C"}, "ref" => :"x.y", "only" => "x", "x" => {"y" => "B"}},
        "de" => {"a" => {"c" => "DE C"}, "ref" => :"x.y"},
        "fr" => {"only" => "y"}
      )
    end

    it "copies the keys with retain, keeping the old reference on the copy" do
      forest.mv_key!(pattern("ref"), "ref2", retain: true)
      expect(forest["en"].get("ref").value).to eq :"a.b"
      expect(forest["en"].get("ref2").value).to eq :"a.b"
    end

    it "keeps an emptied locale, last, so that it is written empty" do
      forest.mv_key!(pattern("only"), "")
      expect(forest.locales).to eq %w[en de fr]
      forest.mv_key!(pattern("{a,ref,only}"), "")
      expect(forest.locales).to eq %w[fr en de]
      expect(forest).to be_empty
    end

    it "moves an emptied locale last" do
      forest.mv_key!(pattern("only"), "")
      expect(forest.locales).to eq %w[en de fr]
      expect(forest["fr"]).to be_empty
      forest2 = described_class.new("fr" => key_tree("only" => "y"), "en" => key_tree("a" => "b"))
      forest2.mv_key!(pattern("only"), "")
      expect(forest2.locales).to eq %w[en fr]
    end

    # The same move with Siblings#mv_key!(root: false) on a forest whose roots are the locales, as mv, cp and rm did
    # before: the trees, the locale order, the results and the warnings must be the same.
    {
      "mv de x" => ["de", "x"],
      "mv '*' x" => ["*", "x"],
      "rm '*'" => ["*", ""],
      "mv a.c a.b.z" => ["a.c", "a.b.z"],
      "mv 'a.*' 'z.\\0'" => ["a.*", 'z.\0'],
      "mv only a.b" => ["only", "a.b"],
      "cp a a.b" => ["a", "a.b", true]
    }.each do |command, (from, to, retain)|
      it "#{command} does what Siblings#mv_key! did on the locale roots" do
        siblings = forest.to_siblings
        expected = nil
        actual = nil
        expected_err = capture_stderr do
          expected = [siblings.mv_key!(pattern(from), to, retain: !!retain), siblings.to_hash, siblings.map(&:key)]
        end
        err = capture_stderr do
          actual = [forest.mv_key!(pattern(from), to, retain: !!retain), forest.to_siblings.to_hash, forest.locales]
        end
        expect(actual[0..1]).to eq(expected[0..1])
        expect(actual[2]).to eq(expected[2]) unless actual[1].empty?
        expect(err).to eq(expected_err)
      end
    end

    it "nests a locale that the pattern matches under the target, and moves it last" do
      forest.mv_key!(pattern("de"), "x")
      expect(forest.locales).to eq %w[en fr de]
      expect(forest["de"].to_hash).to eq("x" => {"a" => {"c" => "DE C"}, "ref" => :"a.b"})
    end

    it "matches the locale and its keys with *" do
      results = forest.mv_key!(pattern("*"), "x")
      expect(results.keys).to include("en", "de", "fr")
    end

    it "warns with the locale in the key, once per conflict, in the order of the locales" do
      conflicting = described_class.new("en" => key_tree("a" => "A", "b" => {"c" => "C"}),
        "de" => key_tree("a" => "DE A", "b" => {"c" => "DE C"}))
      err = capture_stderr { conflicting.mv_key!(pattern("b"), "a") }
      expect(err.scan(/'(\w+)\.a' was a leaf/).flatten).to eq %w[en de]
    end

    it "drops a locale that the pattern itself matches, as Siblings#mv_key! drops its root" do
      expect(forest.mv_key!(pattern("de"), "")).to eq("de" => nil)
      expect(forest.locales).to eq %w[en fr]
    end
  end
end
