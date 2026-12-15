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
      expect(dumped).to include("six \n")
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

  describe "scalar_style" do
    let(:adapter) { I18n::Tasks::Data::Adapter::YamlAdapter }
    let(:tree) do
      {
        "en" => {
          "plain" => "hello",
          "multiline" => "line one\nline two\n",
          "symbol" => :"resolved_reference_target.a",
          "integer" => 1,
          "true" => true,
          "false" => false,
          "nil" => nil,
          "list" => ["a", :b, 2]
        }
      }
    end

    def dump(tree, options)
      adapter.dump(tree, options)
    end

    def preserve(tree, existing, options = {})
      adapter.dump(tree, options.merge(:scalar_style => "preserve", adapter::EXISTING_CONTENT_OPTION => existing))
    end

    describe "auto" do
      it "is byte-identical to the default output" do
        default = dump(tree, {line_width: -1})
        expect(dump(tree, {line_width: -1, scalar_style: "auto"})).to eq(default)
        expect(dump(tree, {"scalar_style" => :auto, :line_width => -1})).to eq(default)
        expect(dump(tree, nil)).to eq(dump(tree, {}))
      end
    end

    describe "invalid value" do
      it "raises a CommandError" do
        expect { dump(tree, {scalar_style: "single"}) }
          .to raise_error(I18n::Tasks::CommandError, /data\.yaml\.write\.scalar_style.*"single".*auto, double_quoted, preserve/)
      end

      it "raises when the data is set up, before a command does any work" do
        task = I18n::Tasks::BaseTask.new(data: {yaml: {write: {scalar_style: "single"}}})
        expect { task.data }.to raise_error(I18n::Tasks::CommandError, /data\.yaml\.write\.scalar_style/)
      end
    end

    describe "double_quoted" do
      it "double-quotes strings, uses literal blocks for newlines and leaves other values alone" do
        expect(dump(tree, {"scalar_style" => "double_quoted"})).to eq(<<~YAML)
          ---
          en:
            plain: "hello"
            multiline: |
              line one
              line two
            symbol: :resolved_reference_target.a
            integer: 1
            'true': true
            'false': false
            nil:
            list:
            - "a"
            - :b
            - 2
        YAML
      end

      it "lets Psych pick the chomping indicator" do
        value = {"keep" => "x\ny\n\n", "strip" => "x\ny"}
        yaml = dump(value, {scalar_style: :double_quoted})
        expect(yaml).to eq(<<~YAML)
          ---
          keep: |+
            x
            y

          strip: |-
            x
            y
        YAML
        expect(adapter.parse(yaml, {})).to eq(value)
      end

      it "keeps emoji unescaped and inside literal blocks" do
        value = {"a" => "hi 😀", "b" => "hi 😀\nthere\n"}
        yaml = dump(value, {scalar_style: "double_quoted"})
        expect(yaml).to eq(%(---\na: "hi 😀"\nb: |\n  hi 😀\n  there\n))
        expect(adapter.parse(yaml, {})).to eq(value)
      end
    end

    describe "preserve" do
      let(:existing) do
        <<~YAML
          ---
          en:
            single: 'one'
            double: "two"
            plain: three
            literal: |
              four
              five
            folded: >
              six
              seven
            dotted.key: 'dotted'
            dotted:
              key: "nested"
        YAML
      end

      let(:tree) do
        {
          "en" => {
            "single" => "one",
            "double" => "two",
            "plain" => "yes",
            "literal" => "four\nfive\n",
            "folded" => "six seven\n",
            "dotted.key" => "dotted",
            "dotted" => {"key" => "nested"},
            "new" => "brand new",
            "symbol" => :"resolved_reference_target.a",
            "integer" => 1,
            "nil" => nil
          }
        }
      end

      it "keeps the style each value has in the file" do
        expect(preserve(tree, existing)).to eq(<<~YAML)
          ---
          en:
            single: 'one'
            double: "two"
            plain: 'yes'
            literal: |
              four
              five
            folded: >
              six seven
            dotted.key: 'dotted'
            dotted:
              key: "nested"
            new: brand new
            symbol: :resolved_reference_target.a
            integer: 1
            nil:
        YAML
      end

      it "lets Psych quote a plain value that now needs it" do
        yaml = preserve({"en" => {"a" => "a: b"}}, "en:\n  a: plain\n")
        expect(yaml).to eq("---\nen:\n  a: 'a: b'\n")
      end

      it "keeps changed values in their old style" do
        yaml = preserve({"en" => {"a" => "changed", "b" => "new\ntext\n"}}, "en:\n  a: \"old\"\n  b: |\n    old\n")
        expect(yaml).to eq("---\nen:\n  a: \"changed\"\n  b: |\n    new\n    text\n")
      end

      it "keeps symbols, integers, booleans and nil as they are even if the file quoted them" do
        value = {"en" => {"s" => :sym, "i" => 1, "t" => true, "n" => nil}}
        yaml = preserve(value, %(en:\n  s: ":sym"\n  i: "1"\n  t: "true"\n  n: ""\n))
        expect(yaml).to eq(value.to_yaml)
      end

      it "writes a quoted value that now has a line break as a literal block" do
        yaml = preserve({"en" => {"a" => "Hello\nWorld\n", "b" => "x\ny\n"}}, "en:\n  a: 'Hello'\n  b: \"x\"\n")
        expect(yaml).to eq("---\nen:\n  a: |\n    Hello\n    World\n  b: |\n    x\n    y\n")
      end

      it "keeps a literal block with emoji a literal block" do
        value = {"en" => {"a" => "hi 😀\nthere\n"}}
        yaml = preserve(value, "en:\n  a: |\n    hi\n    there\n")
        expect(yaml).to eq("---\nen:\n  a: |\n    hi 😀\n    there\n")
        expect(adapter.parse(yaml, {})).to eq(value)
      end

      it "behaves like auto without existing content" do
        expect(adapter.dump(tree, {scalar_style: "preserve"})).to eq(tree.to_yaml)
        expect(preserve(tree, "not: [valid")).to eq(tree.to_yaml)
      end

      it "keeps string keys in config" do
        yaml = adapter.dump({"a" => "x"}, {"scalar_style" => "preserve", adapter::EXISTING_CONTENT_OPTION => "a: 'y'\n"})
        expect(yaml).to eq("---\na: 'x'\n")
      end
    end

    describe "round-trip guard" do
      it "falls back to the default output when the styled output would not read back the same" do
        value = {"a" => "yes", "b" => "x"}
        force_plain = ->(_path, _value) { Psych::Nodes::Scalar::PLAIN }
        allow(adapter).to receive(:style_resolver).and_return(force_plain)
        # A plain `yes` would read back as `true`.
        expect(dump(value, {scalar_style: "double_quoted"})).to eq(value.to_yaml)
      end

      it "falls back to the auto styles, keeping emoji, before Psych's plain output" do
        value = {"a" => "yes", "b" => "😀"}
        allow(adapter).to receive(:style_resolver).and_return(->(_path, _value) { Psych::Nodes::Scalar::PLAIN })
        expect(dump(value, {scalar_style: "double_quoted"})).to eq(%(---\na: 'yes'\nb: "😀"\n))
      end

      it "leaves values libyaml cannot write as a literal block to libyaml" do
        value = {"a" => "trailing space \nnext"}
        yaml = dump(value, {scalar_style: "double_quoted"})
        expect(yaml).to eq(%(---\na: "trailing space \\nnext"\n))
        expect(adapter.parse(yaml, {})).to eq(value)
      end
    end

    describe "with normalize" do
      after { TestCodebase.teardown }

      it "keeps the quoting of the locale file" do
        content = <<~YAML
          ---
          en:
            b: "double"
            a: 'single'
            c:
              d: plain
              e: |
                literal
                block
        YAML
        TestCodebase.setup(
          "config/i18n-tasks.yml" => {"base_locale" => "en", "data" => {"yaml" => {"write" => {"scalar_style" => "preserve"}}}}.to_yaml,
          "config/locales/en.yml" => content
        )
        TestCodebase.run_cmd "normalize"
        TestCodebase.in_test_app_dir do
          expect(File.read("config/locales/en.yml")).to eq(<<~YAML)
            ---
            en:
              a: 'single'
              b: "double"
              c:
                d: plain
                e: |
                  literal
                  block
          YAML
        end
        expect(TestCodebase.run_cmd("check-normalized")).not_to include("en.yml")
      end
    end
  end
end
