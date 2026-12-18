# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/scanners/files/file_reader"

RSpec.describe "FileReader" do
  describe "#read_file" do
    in_test_app("test.txt" => "test")

    it "reads the file" do
      expect(I18n::Tasks::Scanners::Files::FileReader.new.read_file("test.txt")).to eq("test")
    end
  end
end
