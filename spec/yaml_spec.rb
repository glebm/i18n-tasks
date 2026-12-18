# frozen_string_literal: true

require "spec_helper"

RSpec.describe "YAML spec" do
  describe "emoji retention" do
    let(:yaml) do
      {
        "a" => "hello %{world}😀",
        "b" => "foo",
        "c" => {
          "d" => "hello %{name}"
        },
        "e" => "ok"
      }
    end

    it "does not strip emojis from yaml" do
      dumped_yaml = I18n::Tasks::Data::Adapter::YamlAdapter.dump(yaml, {})
      expect(dumped_yaml).to include("😀")
    end
  end

  describe "characters outside the Basic Multilingual Plane" do
    let(:adapter) { I18n::Tasks::Data::Adapter::YamlAdapter }

    def round_trip(tree)
      dumped = adapter.dump(tree, {})
      expect(adapter.parse(dumped, {})).to eq(tree)
      dumped
    end

    it "keeps literal blocks that contain emoji" do
      dumped = round_trip("en" => {"a" => "Hello 👋\nworld\n"})
      expect(dumped).to eq("---\nen:\n  a: |\n    Hello 👋\n    world\n")
    end

    it "writes non-emoji astral characters unescaped" do
      dumped = round_trip("en" => {"math" => "𝐀 bold", "cjk" => "𠀀 rare"})
      expect(dumped).not_to include("\\U")
      expect(dumped).to include("𝐀 bold", "𠀀 rare")
    end

    it "keeps emoji sequences, skin tones, flags and emoji in keys" do
      dumped = round_trip("en" => {"family_👋" => "Family 👨‍👩‍👧 👍🏽 🇩🇪"})
      expect(dumped).to include("family_👋", "Family 👨‍👩‍👧 👍🏽 🇩🇪")
    end

    it "does not turn a literal \\U escape in a translation into a character" do
      dumped = round_trip("en" => {"plain" => 'Regex \U0001F44B', "quoted" => "\\U0001F44B 😀"})
      expect(dumped).to include('Regex \U0001F44B')
    end

    it "keeps Private Use Area characters already in the text" do
      expect(round_trip("en" => {"a" => "\u{E000}\u{E001} 😀 🎉"})).to include("\u{E000}\u{E001} 😀 🎉")
    end

    it "wraps lines where it would without astral characters" do
      long = "#{"word " * 14}end"
      plain = adapter.dump({"en" => {"a" => long.sub("end", "xx")}}, {line_width: 40})
      emoji = adapter.dump({"en" => {"a" => long.sub("end", "😀😀")}}, {line_width: 40})
      expect(emoji.lines.size).to eq(plain.lines.size)
    end

    it "falls back to plain Psych output if the cleaned-up YAML would not read back the same" do
      tree = {"en" => {"a" => "x 😀"}}
      allow(adapter).to receive(:round_trips?).and_return(false)
      expect(adapter.dump(tree, {})).to eq(tree.to_yaml)
    end

    it "keeps trailing spaces rather than escape emoji when stripping them would change a value" do
      tree = {"en" => {"e" => "😀", "v" => %w[six four five one two four six one one two five six].join("  ")}}
      dumped = adapter.dump(tree, {line_width: 40})
      expect(adapter.parse(dumped, {})).to eq(tree)
      # libyaml (MRI) wraps a folded line at a run of spaces and leaves one at the end of the line. SnakeYAML
      # (JRuby) wraps only at a single space, which the line break replaces, so its output has no such line.
      expect(dumped).to include("six \n") if tree.to_yaml(line_width: 40).include?("six \n")
      expect(dumped).to include('"😀"')
      expect(dumped).not_to include("\\U")
    end

    it "checks the round trip with the classes the tree holds permitted" do
      dumped = adapter.dump({"en" => {"d" => Date.new(2020, 1, 1), "e" => "😀"}}, {})
      expect(dumped).to eq("---\nen:\n  d: 2020-01-01\n  e: \"😀\"\n")
    end

    it "writes strings in other encodings without raising" do
      tree = {"en" => {"a" => (+"caf\xE9").force_encoding(Encoding::ISO_8859_1), "e" => "😀"}}
      expect(adapter.parse(adapter.dump(tree, {}), {})).to eq("en" => {"a" => "café", "e" => "😀"})
    end
  end

  describe ".restore_emojis" do
    let(:adapter) { I18n::Tasks::Data::Adapter::YamlAdapter }

    it "restores escapes but leaves escaped backslashes and invalid code points alone" do
      expect(adapter.restore_emojis('"a \U0001F600"')).to eq('"a 😀"')
      expect(adapter.restore_emojis('"a \\\\U0001F600"')).to eq('"a \\\\U0001F600"')
      expect(adapter.restore_emojis('"a \U0000D800"')).to eq('"a \U0000D800"')
    end
  end

  describe "parsing multiline" do
    # https://yaml-multiline.info
    # This spec checks the behaviour of parsing and dumping multiline strings
    # It would be preferable if we could get the same symbols used after dumping
    # But this is the default YAML behaviour.
    let(:source) do
      <<~YAML
        ---
        en:
          literal: |
            hello
            world

            newline
          literal_strip: |-
            hello
            world

            newline
          literal_keep: |+
            hello
            world

            newline
          folded: >
            hello
            world

            newline
          folded_strip: >-
            hello
            world

            newline
          folded_keep: >+
            hello
            world

            newline
      YAML
    end

    it "parses multiline strings" do
      parsed = I18n::Tasks::Data::Adapter::YamlAdapter.parse(source, {})

      expect(parsed.dig("en", "literal")).to eq("hello\nworld\n\nnewline\n")
      expect(parsed.dig("en", "literal_strip")).to eq("hello\nworld\n\nnewline")
      expect(parsed.dig("en", "literal_keep")).to eq("hello\nworld\n\nnewline\n")
      expect(parsed.dig("en", "folded")).to eq("hello world\nnewline\n")
      expect(parsed.dig("en", "folded_strip")).to eq("hello world\nnewline")
      expect(parsed.dig("en", "folded_keep")).to eq("hello world\nnewline\n")

      expected = <<~YAML
        ---
        en:
          literal: |
            hello
            world

            newline
          literal_strip: |-
            hello
            world

            newline
          literal_keep: |
            hello
            world

            newline
          folded: |
            hello world
            newline
          folded_strip: |-
            hello world
            newline
          folded_keep: |
            hello world
            newline
      YAML

      dumped = I18n::Tasks::Data::Adapter::YamlAdapter.dump(parsed, {})
      expect(dumped).to eq(expected)
    end
  end
end
