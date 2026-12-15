# frozen_string_literal: true

require "spec_helper"

RSpec.describe "DEPRECATIONS.md" do
  let(:root) { File.expand_path("..", __dir__) }
  let(:doc) { File.read(File.join(root, "DEPRECATIONS.md"), encoding: "UTF-8") }
  let(:rows) { doc.lines.select { |line| line.start_with?("| ") && !line.start_with?("| Deprecated", "| ---") } }
  # Rows for warn_deprecated_method name the method as `BaseTask#name`; the others are for warn_deprecated calls.
  let(:warning_rows) { rows.reject { |row| row.include?("`BaseTask#") } }
  let(:sources) do
    Dir[File.join(root, "lib/**/*.rb")].to_h do |file|
      [file.delete_prefix("#{root}/"), File.read(file, encoding: "UTF-8").gsub(/^\s*#.*$/, "")]
    end
  end

  it "has a row for each warn_deprecated call in lib, in the file that makes it" do
    sources.each do |path, source|
      next if path == "lib/i18n/tasks/logging.rb" # defines warn_deprecated, and calls it for warn_deprecated_method

      calls = source.scan(/\bwarn_deprecated\b(?!_)/).size
      next if calls.zero?

      expect(warning_rows.count { |row| row.include?("`#{path}`") }).to eq(calls), "#{path}: #{calls} warn_deprecated calls"
    end
  end

  it "has a row for each method deprecated with warn_deprecated_method, in the file that makes the call" do
    sources.each do |path, source|
      source.scan(/\bwarn_deprecated_method\b\(?\s*(?:"|'|:)(\w+[?!]?)/).flatten.each do |name|
        row = rows.find { |r| r.include?("`BaseTask##{name}`") }
        expect(row).to be_present, "#{name} has no row"
        expect(row).to include("`#{path}`")
      end
    end
  end

  it "finds the calls however they are written" do
    calls = "x and warn_deprecated 'a'\nwarn_deprecated(\"b\")\nLogging.warn_deprecated 'c'; warn_deprecated_method(:d, 'e')\nwarn_deprecated_method \"f?\", 'g'"
    expect(calls.scan(/\bwarn_deprecated\b(?!_)/).size).to eq 3
    expect(calls.scan(/\bwarn_deprecated_method\b\(?\s*(?:"|'|:)(\w+[?!]?)/).flatten).to eq %w[d f?]
  end
end
