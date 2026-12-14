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
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"nested" => {"ref" => :"target.en", "self" => :"nested.self"}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"nested" => {"ref" => :"target.de"}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "warns about a self-referencing key with its full key" do
      expect { task.process_references(build_tree({})) }.to output(
        "rspec: [WARN] Self-referencing key \"nested.self\" in \"en\"\n"
      ).to_stderr
    end

    # As on main, references that point to different keys in different locales are not reported as conflicting, at
    # any level: merge_node! takes the other value before calling on_leaves_merge. The later locale's value wins.
    it "merges the references of all the locales" do
      _raw, resolved, refs = nil
      expect { _raw, resolved, refs = task.process_references(build_tree("nested" => {"ref" => nil})) }
        .to output(/Self-referencing key "nested.self"/).to_stderr
      expect(refs.key_names(root: true)).to eq ["nested.ref"]
      expect(resolved.key_names(root: true)).to eq ["target.de"]
    end
  end
end
