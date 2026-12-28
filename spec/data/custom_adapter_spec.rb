# frozen_string_literal: true

require "spec_helper"

# A data adapter of its own, as the README describes, that looks at the forest it is given to write.
class RecordingDataAdapter < I18n::Tasks::Data::FileSystem
  register_adapter :yaml, "*.yml", I18n::Tasks::Data::Adapter::YamlAdapter

  class << self
    attr_accessor :written_locales, :merged_locales, :removed_locales
  end

  def write(forest)
    self.class.written_locales = forest.map(&:key)
    super
  end

  def merge!(forest)
    (self.class.merged_locales ||= []).concat(forest.map(&:key))
    super
  end

  def remove_by_key!(forest)
    (self.class.removed_locales ||= []).concat(forest.map(&:key))
    super
  end
end

RSpec.describe "A custom data adapter" do
  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de], "search" => {"mode" => "rails"},
                                  "data" => {"adapter" => "RecordingDataAdapter"}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A", "b" => "B"}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a" => "DE A", "extra" => "DE X"}}.to_yaml,
      "app/models/x.rb" => "t('a'); t('used.missing')"
    )
    RecordingDataAdapter.written_locales = RecordingDataAdapter.merged_locales = nil
    RecordingDataAdapter.removed_locales = nil
    ex.call
    TestCodebase.teardown
  end

  %w[mv cp rm].each do |command|
    it "gets a forest whose roots are the locales from #{command}" do
      args = (command == "rm") ? ["a"] : %w[a moved]
      TestCodebase.run_cmd(command, *args)
      expect(RecordingDataAdapter.written_locales).to eq %w[en de]
    end
  end

  it "gets a forest whose roots are the locales to merge from add-missing" do
    TestCodebase.run_cmd("add-missing")
    expect(RecordingDataAdapter.merged_locales).to eq %w[en de]
    expect(TestCodebase.in_test_app_dir { YAML.load_file("config/locales/de.yml")["de"] }).to include("b" => "B")
  end

  it "gets a forest whose roots are the locales to remove from remove-unused" do
    TestCodebase.run_cmd("remove-unused", "-y")
    expect(RecordingDataAdapter.removed_locales).to eq %w[en de]
  end

  it "gets a forest whose roots are the locales to remove from prune" do
    TestCodebase.run_cmd("prune", "--confirm")
    expect(RecordingDataAdapter.removed_locales).to eq %w[de]
  end

  it "writes what mv moved" do
    TestCodebase.run_cmd("mv", "a", "moved")
    expect(TestCodebase.in_test_app_dir { YAML.load_file("config/locales/de.yml") }).to eq("de" => {"moved" => "DE A", "extra" => "DE X"})
  end
end
