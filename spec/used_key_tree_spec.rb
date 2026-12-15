# frozen_string_literal: true

require "spec_helper"

RSpec.describe "UsedKeys#used_key_tree" do
  let(:task) { I18n::Tasks::BaseTask.new }

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en es]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"used" => "Used", "link" => :target, "target" => "T", "unused" => "U"}}.to_yaml,
      "config/locales/es.yml" => {"es" => {"used" => "Usado"}}.to_yaml,
      "app/models/example.rb" => %(I18n.t("used")\nI18n.t("link")\nI18n.t("missing")\n)
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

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
    tree = task.send(:build_used_key_tree, strict: true)
    allow(task).to receive(:build_used_key_tree).and_return(tree)
    expect(task.used_tree(strict: true).get("used").children.first).to equal(tree.first)
  end
end
