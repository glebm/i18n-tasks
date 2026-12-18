# frozen_string_literal: true

require "yaml"

RSpec.describe "README.md" do
  let(:readme) { File.read("README.md", encoding: "UTF-8") }

  it "has valid YAML in ```yaml blocks" do
    # A block may be indented in a list or quoted with `> `: take that prefix off each of its lines.
    blocks = readme.scan(/^([ >]*)```yaml\n(.*?)^\1```/m).map do |prefix, body|
      body.gsub(/^#{Regexp.escape(prefix)}/, "")
    end
    expect(blocks.size).to eq(readme.scan(/```yaml$/).size)
    blocks.each do |block|
      # The config file is read as ERB first: leave its tags out.
      yaml = block.gsub(/<%.*?%>/, "")
      expect { YAML.load(yaml) }.not_to raise_error, "Invalid YAML in README.md:\n#{block}"
    end
  end
end
