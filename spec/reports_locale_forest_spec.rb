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
