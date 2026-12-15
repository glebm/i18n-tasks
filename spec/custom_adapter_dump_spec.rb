# frozen_string_literal: true

require "spec_helper"

# Overrides `adapter_dump` with the two arguments it had before `scalar_style: preserve`.
class TwoArgumentDumpDataAdapter < I18n::Tasks::Data::FileSystem
  register_adapter :yaml, "*.yml", I18n::Tasks::Data::Adapter::YamlAdapter

  class << self
    attr_accessor :dumped_formats
  end

  def adapter_dump(tree, format)
    (self.class.dumped_formats ||= []) << format
    super
  end
end

RSpec.describe "A custom data adapter that overrides adapter_dump(tree, format)" do
  after { TestCodebase.teardown }

  it "is still called by normalize and check-normalized" do
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en",
                                  "data" => {"adapter" => "TwoArgumentDumpDataAdapter",
                                             "yaml" => {"write" => {"scalar_style" => "preserve"}}}}.to_yaml,
      "config/locales/en.yml" => "en:\n  b: 'B'\n  a: A\n"
    )
    TwoArgumentDumpDataAdapter.dumped_formats = nil
    TestCodebase.run_cmd("normalize")
    expect(TestCodebase.in_test_app_dir { File.read("config/locales/en.yml") }).to eq("---\nen:\n  a: A\n  b: B\n")
    expect(TestCodebase.run_cmd("check-normalized")).not_to include("en.yml")
    expect(TwoArgumentDumpDataAdapter.dumped_formats).to eq %i[yaml yaml]
  end
end
