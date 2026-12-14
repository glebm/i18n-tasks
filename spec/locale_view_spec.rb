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
    it "yields the keys without the locale" do
      expect(task.data_view.keys.map { |locale, key, _| "#{locale}:#{key}" }).to match_array(expected_keys)
    end

    it "returns the same forest as data_forest" do
      expect(task.data_view.to_siblings.to_hash).to eq task.data_forest.to_hash
    end

    it "copies only the selected keys, and changes nothing stored" do
      before = snapshot
      selected = task.data_view.select_keys { |_locale, _key, node| node.reference? }
      expect(selected.keys.map { |locale, key, _| "#{locale}:#{key}" }).to eq ["en:link"]
      selected.to_siblings.nodes { |node| node.data[:changed] = true }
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

    # The file is read for each locale, so each key is held once per locale read.
    let(:expected_keys) { %w[en:a.b en:a. en:link en-GB:a.b de:a.b] * 2 }

    it_behaves_like "a view of the stored trees"
  end
end
