# frozen_string_literal: true

require "spec_helper"

# A data adapter of its own, as the README describes, that looks at the forest it is given to write.
class RecordingDataAdapter < I18n::Tasks::Data::FileSystem
  register_adapter :yaml, "*.yml", I18n::Tasks::Data::Adapter::YamlAdapter

  class << self
    attr_accessor :written_locales
  end

  def write(forest)
    self.class.written_locales = forest.map(&:key)
    super
  end
end

RSpec.describe "A custom data adapter" do
  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                  "data" => {"adapter" => "RecordingDataAdapter"}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A", "b" => "B"}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a" => "DE A"}}.to_yaml
    )
    RecordingDataAdapter.written_locales = nil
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

  it "writes what mv moved" do
    TestCodebase.run_cmd("mv", "a", "moved")
    expect(TestCodebase.in_test_app_dir { YAML.load_file("config/locales/de.yml") }).to eq("de" => {"moved" => "DE A"})
  end
end
