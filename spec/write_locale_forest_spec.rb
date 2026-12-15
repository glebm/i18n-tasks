# frozen_string_literal: true

require "spec_helper"

RSpec.describe "BaseTask#write_locale_forest!" do
  let(:task) { I18n::Tasks::BaseTask.new }

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A", "b" => {"c" => "C"}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a" => "A"}}.to_yaml
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  # The emptied locale reaches the adapter as an empty locale root, which the file system adapter writes by removing
  # the file that held only that locale's keys, as `rm` of every key of a locale does.
  it "writes the changed locales, and an emptied locale" do
    forest = task.locale_forest_copy
    forest["en"].get("b.c").value = "Changed"
    forest["de"] = I18n::Tasks::Data::Tree::Siblings.new
    written = nil
    allow(task.data).to receive(:write).and_wrap_original { |original, tree| original.call(written = tree) }
    task.write_locale_forest!(forest)

    expect(written.map(&:key)).to eq %w[en de]
    expect(written.get("de").children).to be_empty

    expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"a" => "A", "b" => {"c" => "Changed"}})
    expect(File).not_to exist("config/locales/de.yml")
  end
end
