# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Terminal reports of a LocaleForest" do
  include CaptureStd

  let(:task) { I18n::Tasks::BaseTask.new }
  let(:report) { I18n::Tasks::Reports::Terminal.new(task) }
  let(:forest) do
    I18n::Tasks::Data::LocaleForest.new(
      "en" => I18n::Tasks::Data::Tree::Siblings.from_nested_hash(
        "b" => "B", "a.b" => "dotted", "a" => {"b" => "nested", "" => "blank", "var" => "%{scope}"}
      ),
      "de" => I18n::Tasks::Data::Tree::Siblings.from_nested_hash("z" => "Z", "c" => {"d" => "%{count}"}),
      "fr" => I18n::Tasks::Data::Tree::Siblings.new
    ).tap { |f| f.each_locale { |_locale, tree| tree.leaves { |leaf| leaf.data[:type] = :test } } }
  end

  def output(&block)
    out = nil
    err = capture_stderr { out = capture_stdout(&block) }
    [out, err]
  end

  %i[unused_keys eq_base_keys show_tree inconsistent_interpolations].each do |report_name|
    it "prints #{report_name} as for the same forest with locale roots, without copying it" do
      expected = output { report.send(report_name, forest.to_siblings) }
      expect(forest).not_to receive(:to_siblings)
      expect(output { report.send(report_name, forest) }).to eq expected
      expect(expected.first).to include("a.b")
    end
  end

  it "prints reserved_interpolations as for the same forest with locale roots" do
    reserved = forest.map_locales { |_locale, tree| tree.select_key_paths { |_path, node| node.value.to_s.include?("%{") } }
    reserved.each_locale { |_locale, tree| tree.leaves { |leaf| leaf.value = leaf.value.scan(/%\{\w+\}/) } }
    expected = output { report.reserved_interpolations(reserved.to_siblings) }
    expect(output { report.reserved_interpolations(reserved) }).to eq expected
    expect(expected.last).to include("Reserved interpolations (2)")
  end
end

RSpec.describe "remove-unused confirmation" do
  include CaptureStd

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de fr]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"used" => "U", "a.b" => "dotted"}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"used" => "U", "other" => "O"}}.to_yaml,
      "config/locales/fr.yml" => {"fr" => {"used" => "U"}}.to_yaml,
      "app/a.rb" => %(t("used"))
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  it "counts the unused keys matching the pattern and names only the locales that have some" do
    ENV.delete("CONFIRM")
    commands = I18n::Tasks::Commands.new(I18n::Tasks::BaseTask.new)
    question = nil
    allow(commands).to receive(:agree) { |msg| (question = msg) && false }
    capture_stderr { capture_stdout { expect { commands.remove_unused(pattern: "{a.b,other}") }.to raise_error(SystemExit) } }
    expect(Rainbow.uncolor(question)).to start_with(I18n.t("i18n_tasks.remove_unused.confirm", count: 2, locales: "de, en"))
  end
end
