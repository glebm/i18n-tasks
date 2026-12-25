# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Reference keys" do
  let(:task) { I18n::Tasks::BaseTask.new }

  describe "#process_references" do
    it "resolves plain references" do
      result = task.process_references(
        build_tree(
          "reference" => nil,
          "not-a-reference" => nil
        ),
        build_tree(
          "reference" => :resolved
        )
      )
      expect(result.map(&:to_hash)).to(
        eq [{"reference" => nil},
          {"resolved" => nil},
          {"reference" => nil}]
      )
    end

    it "resolves nested references" do
      result = task.process_references(
        build_tree(
          "reference" => {"a" => nil, "b" => {"c" => nil}},
          "not-a-reference" => nil
        ),
        build_tree(
          "reference" => :resolved
        )
      )
      expect(result.map(&:to_hash)).to(
        eq [{"reference" => {"a" => nil, "b" => {"c" => nil}}},
          {"resolved" => {"a" => nil, "b" => {"c" => nil}}},
          {"reference" => nil}]
      )
    end

    it "resolves nested references with nested keys" do
      result = task.process_references(
        build_tree(
          "nested" => {"reference" => {"a" => nil, "b" => {"c" => nil}}},
          "not-a-reference" => nil
        ),
        build_tree(
          "nested" => {"reference" => :resolved}
        )
      )
      expect(result.map(&:to_hash)).to(
        eq [{"nested" => {"reference" => {"a" => nil, "b" => {"c" => nil}}}},
          {"resolved" => {"a" => nil, "b" => {"c" => nil}}},
          {"nested" => {"reference" => nil}}]
      )
    end

    it "resolves nested references with nested keys and nested reference targets" do
      result = task.process_references(
        build_tree(
          "nested" => {"reference" => {"a" => nil, "b" => {"c" => nil}}},
          "not-a-reference" => nil
        ),
        build_tree(
          "nested" => {"reference" => :"resolved.nested"}
        )
      )
      expect(result.map(&:to_hash)).to(
        eq [{"nested" => {"reference" => {"a" => nil, "b" => {"c" => nil}}}},
          {"resolved" => {"nested" => {"a" => nil, "b" => {"c" => nil}}}},
          {"nested" => {"reference" => nil}}]
      )
    end

    it "returns empty array when nothing to resolve" do
      result = task.process_references(
        build_tree("not-a-reference" => nil),
        build_tree("reference" => :resolved)
      )
      expect(result.map(&:to_hash)).to(eq [{}, {}, {}])
    end
  end

  describe "references in the locale data" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"nested" => {"ref" => :"target.en", "self" => :"nested.self"}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"nested" => {"ref" => :"target.de"}}}.to_yaml
    )

    it "warns about a self-referencing key with its full key" do
      expect { task.process_references(build_tree({})) }.to output(
        /\Arspec: \[WARN\] Self-referencing key "nested\.self" in "en"\n/
      ).to_stderr
    end

    it "warns about references that point to different keys in different locales, the later locale's reference wins" do
      _raw, resolved, refs = nil
      expect { _raw, resolved, refs = task.process_references(build_tree("nested" => {"ref" => nil})) }.to output(
        "rspec: [WARN] Self-referencing key \"nested.self\" in \"en\"\n" \
        "rspec: [WARN] Conflicting references: nested.ref ⮕ target.en in en, but ⮕ target.de in de\n"
      ).to_stderr
      expect(refs.key_names(root: true)).to eq ["nested.ref"]
      expect(resolved.key_names(root: true)).to eq ["target.de"]
    end
  end

  describe "references in a file with several locales" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en", "locales" => %w[en de fr], "data" => {"read" => ["config/locales/all.yml"]}
      }.to_yaml,
      "config/locales/all.yml" => {
        "en" => {"ref" => :a, "self" => :self}, "de" => {"ref" => :b}, "fr" => {"ref" => :b}
      }.to_yaml
    )

    it "warns with the locale of each reference" do
      expect { task.process_references(build_tree({})) }.to output(
        "rspec: [WARN] Self-referencing key \"self\" in \"en\"\n" \
        "rspec: [WARN] Conflicting references: ref ⮕ a in en, but ⮕ b in de\n"
      ).to_stderr
    end

    it "does not change the locale data" do
      locales = -> { task.data["en"].leaves.map { |node| node.data[:locale] } }
      expect { capture_stderr { task.process_references(build_tree({})) } }.not_to(change(&locales))
    end
  end

  describe "references that are the same in every locale" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"ref" => :target, "nested" => {"ref" => :target}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"ref" => :target, "nested" => {"ref" => :target}}}.to_yaml
    )

    it "does not warn" do
      expect { task.process_references(build_tree({})) }.not_to output.to_stderr
    end
  end
end
