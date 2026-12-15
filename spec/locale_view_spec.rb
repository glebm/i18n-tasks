# frozen_string_literal: true

require "spec_helper"

RSpec.describe "LocaleView" do
  let(:task) { I18n::Tasks::BaseTask.new }

  def stored_nodes
    task.locales.flat_map { |locale| task.data[locale].nodes.to_a }
  end

  # Reads the instance variables, so that taking the snapshot creates no data hash and memoizes no key.
  def snapshot
    stored_nodes.map do |node|
      [node.object_id, node.value.dup, node.instance_variable_get(:@data).dup,
        node.instance_variable_get(:@full_key).dup, node.children&.map(&:object_id)]
    end
  end

  shared_examples "a view of the stored trees" do
    it "selects the keys without the locale" do
      selected = task.data_view.select_keys { true }
      expect(selected.keys.map { |locale, path, _| "#{locale}:#{path}" }).to match_array(expected_keys)
    end

    it "returns the same forest as data_forest" do
      expect(task.data_view.to_siblings.to_hash).to eq silence_deprecation { task.data_forest.to_hash }
    end

    it "copies the same forest as data_forest with locale_forest_copy, its replacement" do
      expected = nil
      silence_deprecation { capture_stderr { expected = task.data_forest } }
      copy = nil
      capture_stderr { copy = task.locale_forest_copy.to_siblings(keep_empty: true) }
      expect(copy.to_hash).to eq expected.to_hash
      expect(copy.leaves.map(&:data)).to eq expected.leaves.map(&:data)
    end

    it "copies only the selected keys, and changes nothing stored" do
      before = snapshot
      selected = task.data_view.select_keys { |_locale, _key, node| node.reference? }
      expect(selected.keys.map { |locale, key, _| "#{locale}:#{key}" }).to eq ["en:link"]
      selected.to_siblings.nodes { |node| node.data[:changed] = true }
      expect(snapshot).to eq before
    end

    it "copies every locale's tree once into a LocaleForest, and changes nothing stored" do
      before = snapshot
      expected = I18n::Tasks::Data::LocaleForest.from_siblings(task.data_view.to_siblings).to_hash
      forest = task.data_view.to_locale_forest
      expect(forest.to_hash).to eq expected
      forest.each_locale do |_locale, tree|
        tree.nodes do |node|
          node.data[:changed] = true
          node.value = "changed" if node.leaf?
        end
      end
      expect(snapshot).to eq before
      expect(task.locale_forest_copy.to_hash).to eq expected
    end

    it "copies the locale's own tree for locale_tree" do
      task.locales.each do |locale|
        tree = task.locale_tree(locale)
        expect(tree.to_hash).to eq task.locale_tree_view(locale).to_hash
        expect(tree.parent).to be_nil
        expect(tree.nodes.to_a.map(&:object_id) & stored_nodes.map(&:object_id)).to be_empty
      end
    end

    it "prints keys and key-value tables without keeping keys or data on the stored nodes" do
      before = snapshot
      forest = task.data_view.to_siblings
      forest.key_names(root: true)
      forest.key_values(root: true)
      forest.root_key_value_data(true)
      expect(snapshot).to eq before
    end
  end

  context "with a file per locale" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"a" => {"b" => "B", "" => "blank"}, "link" => :"a.b"},
                                    "en-GB" => {"a" => {"b" => "B"}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"a" => {"b" => "B"}, "empty" => {}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    let(:expected_keys) { %w[en:a.b en:a. en:link en-GB:a.b de:a.b] }

    it_behaves_like "a view of the stored trees"

    it "needs a block to select keys" do
      expect { task.data_view.select_keys }.to raise_error(ArgumentError)
    end

    it "hands out the stored roots, not copies" do
      expect(task.data_view.to_siblings.map(&:object_id)).to eq stored_nodes.select { |node| node.parent.nil? }.map(&:object_id)
    end
  end

  context "with all locales in one file" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                    "data" => {"read" => %w[config/locales/all.yml]}}.to_yaml,
        "config/locales/all.yml" => {"en" => {"a" => {"b" => "B", "" => "blank"}, "link" => :"a.b"},
                                     "en-GB" => {"a" => {"b" => "B"}},
                                     "de" => {"a" => {"b" => "B"}, "empty" => {}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    # The file is read for each locale, but select_keys merges a locale's roots, so each key is listed once.
    let(:expected_keys) { %w[en:a.b en:a. en:link en-GB:a.b de:a.b] }

    it_behaves_like "a view of the stored trees"
  end

  context "with a locale in the files of two locales" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"a" => "A"}, "de" => {"a" => "en.yml"}, "am" => nil}.to_yaml,
        "config/locales/de.yml" => {"de" => {"a" => {"b" => "B"}}, "am" => nil}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "merges the locale's roots in the order data_forest does, with the same warnings" do
      expected = nil
      main_warnings = silence_deprecation { capture_stderr { expected = I18n::Tasks::BaseTask.new.data_forest.to_hash } }
      view = I18n::Tasks::BaseTask.new.data_view
      view_warnings = capture_stderr { expect(view.to_siblings.to_hash).to eq expected }
      expect(view_warnings).to eq main_warnings
      expect(main_warnings).to include "'de.a' was a leaf, now has children"
    end

    it "copies the merged locales into a LocaleForest with the same warnings, and merges again on next use" do
      expected = nil
      main_warnings = silence_deprecation do
        capture_stderr { expected = I18n::Tasks::Data::LocaleForest.from_siblings(I18n::Tasks::BaseTask.new.data_forest) }
      end
      before = snapshot
      view = task.data_view
      forest = nil
      expect(capture_stderr { forest = view.to_locale_forest }).to eq main_warnings
      expect(forest.to_hash).to eq expected.to_hash
      expect(forest.to_hash).to include("am" => {}, "de" => {"a" => {"b" => "B"}})
      forest.each_locale { |_locale, tree| tree.nodes { |node| node.data[:changed] = true } }
      expect(snapshot).to eq before

      again = nil
      capture_stderr { again = view.to_locale_forest }
      expect(again.to_hash).to eq expected.to_hash
      expect(again["de"]).not_to equal forest["de"]
      expect(view.to_siblings.get("de.a.b").full_key).to eq "de.a.b"
    end

    it "leaves a to_siblings result taken before to_locale_forest as it was" do
      view = task.data_view
      old = nil
      forest = nil
      capture_stderr do
        old = view.to_siblings
        forest = view.to_locale_forest
      end
      expected = old.to_hash
      forest["de"].get("a.b").value = "changed"
      forest["de"].nodes { |node| node.data[:changed] = true }
      expect(old.to_hash).to eq expected
      expect(old.get("de").children.parent).to equal old.get("de")
      expect(old.get("de.a.b").data).not_to include(:changed)
    end

    it "copies a locale held by several files" do
      before = snapshot
      capture_stderr { task.data_view.to_siblings.get("de").nodes { |node| node.data[:changed] = true } }
      expect(snapshot).to eq before
    end
  end

  # data_forest is deprecated, but still the reference for how the view merges a locale's roots
  def silence_deprecation
    already = I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.include?("data_forest")
    I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED << "data_forest"
    yield
  ensure
    I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.delete("data_forest") unless already
  end

  def capture_stderr
    old = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = old
  end
end
