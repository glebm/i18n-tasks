# frozen_string_literal: true

require "yaml"

RSpec.describe "README.md" do
  let(:readme) { File.read("README.md", encoding: "UTF-8") }

  it "has valid YAML in ```yaml blocks" do
    # A block may be indented in a list or quoted with `> `: take that prefix off each of its lines. A blank line in a
    # quote is often a bare `>`, without the trailing space.
    blocks = readme.scan(/^([ >]*)```yaml\n(.*?)^\1```/m).map do |prefix, body|
      body.gsub(/^(?:#{Regexp.escape(prefix)}|#{Regexp.escape(prefix.rstrip)}$)/, "")
    end
    expect(blocks.size).to eq(readme.scan(/```yaml$/).size),
      "Read #{blocks.size} of the README's ```yaml blocks. Does each one close with ``` at the same indent or quote?"
    blocks.each do |block|
      # The config file is read as ERB first: leave its tags out.
      yaml = block.gsub(/<%.*?%>/, "")
      expect { YAML.load(yaml) }.not_to raise_error, "Invalid YAML in README.md:\n#{block}"
    end
  end
end
