# frozen_string_literal: true

require "spec_helper"

RSpec.describe "DEPRECATIONS.md" do
  let(:root) { File.expand_path("..", __dir__) }
  let(:doc) { File.read(File.join(root, "DEPRECATIONS.md"), encoding: "UTF-8") }
  let(:rows) { doc.lines.select { |line| line.start_with?("| `", "| A ") } }

  it "has a row for each warn_deprecated call in lib, in the file that makes it" do
    Dir[File.join(root, "lib/**/*.rb")].each do |file|
      path = file.delete_prefix("#{root}/")
      next if path == "lib/i18n/tasks/logging.rb" # defines them; warn_deprecated_method is checked below
      calls = File.read(file, encoding: "UTF-8").scan(/^\s*warn_deprecated[ (]/).size
      next if calls.zero?

      expect(rows.count { |row| row.include?("`#{path}`") }).to eq(calls), "#{path}: #{calls} warn_deprecated calls"
    end
  end

  it "has a row for each method deprecated with warn_deprecated_method" do
    Dir[File.join(root, "lib/**/*.rb")].each do |file|
      File.read(file, encoding: "UTF-8").scan(/warn_deprecated_method "(\w+)"/).flatten.each do |name|
        expect(rows.grep(/`(BaseTask#)?#{name}`/)).to be_present, "#{name} has no row"
      end
    end
  end
end
