# frozen_string_literal: true

require "spec_helper"

RSpec.describe "UsedKeys#used_key_tree" do
  include CaptureStd

  let(:task) { I18n::Tasks::BaseTask.new }

  describe "with keys used directly and through a reference" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en es]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"used" => "Used", "link" => :target, "target" => "T", "unused" => "U"}}.to_yaml,
      "config/locales/es.yml" => {"es" => {"used" => "Usado"}}.to_yaml,
      "app/models/example.rb" => %(I18n.t("used")\nI18n.t("link")\nI18n.t("missing")\n)
    )

    it "is the key tree under the `used` root of used_tree, with the references resolved" do
      expect(task.used_key_tree.to_hash).to eq(task.used_tree(strict: true).get("used").children.to_hash)
      expect(task.used_key_tree.parent).to be_nil
      expect(task.used_key_tree.key_names(root: true)).to contain_exactly("used", "missing", "link", "target")
    end

    it "keeps the occurrences and the reference types of used_tree" do
      tree = task.used_key_tree
      used = task.used_tree(strict: true).get("used").children
      %w[used link target].each do |key|
        expect(tree.get(key).data.except(:occurrences)).to eq used.get(key).data.except(:occurrences)
        expect(tree.get(key).data[:occurrences].map(&:path)).to eq used.get(key).data[:occurrences].map(&:path)
      end
    end

    it "puts the key tree under the used root without copying it" do
      tree = I18n::Tasks::Data::Tree::Siblings.from_nested_hash("a" => "A")
      used = task.send(:used_root, tree, nil)
      expect(used.get("used").children.first).to equal(tree.first)
      expect(used.get("used.a").full_key).to eq "used.a"
    end
  end

  context "with a reference that resolves under a key used in the source" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"group" => {"x" => "X"}, "nested_link" => :group}}.to_yaml,
      "app/models/example.rb" => %(I18n.t("group")
I18n.t("nested_link.x")
)
    )

    it "does not warn that a used key was a leaf" do
      err = capture_stderr do
        task.used_tree
        task.missing_locale_forest
        task.unused_locale_forest
      end
      expect(err).not_to include("was a leaf")
      expect(task.used_key_tree.key_names(root: true)).to contain_exactly("group.x", "nested_link")
    end
  end

  [%w[section section.title], %w[section.title section]].each do |keys|
    context "when the source uses #{keys.join(" before ")}" do
      in_test_app(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"section" => {"body" => "Body"}}}.to_yaml,
        "app/models/example.rb" => keys.map { |key| "I18n.t(\"#{key}\")\n" }.join
      )

      it "has both keys with their own occurrences, and missing reports the key under the other" do
        tree = task.used_key_tree
        keys.each.with_index(1) do |key, line|
          expect(tree.get(key).data[:occurrences].map(&:line_num)).to eq [line]
        end
        expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names(root: true)).to eq ["en.section.title"]
      end
    end
  end
end
