# frozen_string_literal: true

require "spec_helper"

# Commands print, remove and prune keys whose segments are blank or contain a dot as themselves, not as their parent or
# as nested keys. Which keys the queries find is specified in spec/key_segments_spec.rb, without the CLI.
RSpec.describe "Commands with blank and dotted key segments" do
  delegate :run_cmd, to: :TestCodebase

  describe "a blank top-level key" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de], "search" => {"mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"" => "Blank", "title" => "Title"}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"title" => "Titel"}}.to_yaml
    )

    it "missing reports it without raising" do
      expect(YAML.load(run_cmd("missing", "-fyaml"))).to eq("de" => {"" => "Blank"})
    end

    it "remove-unused removes only it" do
      File.write("config/locales/de.yml", {"de" => {"" => "Blank", "title" => "Titel"}}.to_yaml)
      FileUtils.mkdir_p("app")
      File.write("app/a.rb", 't("title")')
      run_cmd("remove-unused", "-y")
      expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"title" => "Title"})
      expect(YAML.load_file("config/locales/de.yml")).to eq("de" => {"title" => "Titel"})
    end
  end

  describe "a blank key next to a used key" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "ignore_unused" => ["other.*"], "search" => {"mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"nested" => {"" => "Blank", "used" => "Used"}}}.to_yaml,
      "app/a.rb" => 't("nested.used")'
    )

    it "remove-unused keeps the used key" do
      run_cmd("remove-unused", "-y")
      expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"nested" => {"used" => "Used"}})
    end
  end

  describe "blank keys piped from unused -f keys into data-remove -f keys" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"]}}.to_yaml,
      "config/locales/en.yml" => {"en" => {
        "" => "Top", "nested" => {"" => "Blank", "used" => "Used"}, "title" => "Title"
      }}.to_yaml,
      "app/a.rb" => 't("nested.used"); t("title")'
    )

    it "remove only the blank keys" do
      unused = run_cmd("unused", "-fkeys")
      expect(unused.split("\n")).to contain_exactly("en.", "en.nested.")
      run_cmd("data-remove", "-fkeys", "-S", unused)
      expect(YAML.load_file("config/locales/en.yml"))
        .to eq("en" => {"nested" => {"used" => "Used"}, "title" => "Title"})
    end
  end

  describe "a key and a key under it in data-remove -f keys input" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => {"b" => "B", "c" => "C"}, "title" => "Title"}}.to_yaml
    )

    ["en.a.b en.a", "en.a en.a.b"].each do |keys|
      it "remove the whole parent for #{keys.inspect}" do
        run_cmd("data-remove", "-fkeys", "-S", keys)
        expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"title" => "Title"})
      end
    end
  end

  describe "flat dotted keys in data-remove input" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"common" => {"save" => "Save", "cancel" => "Cancel"}}}.to_yaml
    )

    it "remove the nested key" do
      run_cmd("data-remove", "-fjson", "-S", {"en" => {"common.save" => 1}}.to_json)
      expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"common" => {"cancel" => "Cancel"}})
    end

    it "do not remove a parent for a key with a trailing dot" do
      run_cmd("data-remove", "-fjson", "-S", {"en" => {"common." => 1, "x" => 1}, "en." => 1}.to_json)
      expect(YAML.load_file("config/locales/en.yml"))
        .to eq("en" => {"common" => {"save" => "Save", "cancel" => "Cancel"}})
    end

    it "skip a null key" do
      run_cmd("data-remove", "-fyaml", "-S", "en:\n  ~: x\n  common:\n    save: 1\n")
      expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"common" => {"cancel" => "Cancel"}})
    end
  end

  describe "a dotted key the base locale has only nested" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => {"b" => "nested"}}}.to_yaml,
      "config/locales/de.yml" => {"de" => {"a.b" => "punktiert", "a" => {"b" => "verschachtelt"}}}.to_yaml
    )

    it "prune removes it" do
      run_cmd("prune", "-y")
      expect(YAML.load_file("config/locales/de.yml")).to eq("de" => {"a" => {"b" => "verschachtelt"}})
    end
  end

  describe "plural groups under blank and dotted keys" do
    in_test_app do
      plural = {"one" => "%{count} thing", "other" => "%{count} things"}
      {
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"" => plural, "nested" => {"" => plural}, "a.b" => plural}}.to_yaml,
        "config/locales/de.yml" => {"de" => {
          "" => {"one" => "eins"}, "nested" => {"" => {"one" => "eins"}}, "a.b" => {"one" => "eins"}
        }}.to_yaml
      }
    end

    it "missing reports each group under its own key" do
      expect(YAML.load(run_cmd("missing", "-fyaml"))).to eq(
        "de" => {"" => {"one" => "eins"}, "nested" => {"" => {"one" => "eins"}}, "a.b" => {"one" => "eins"}}
      )
    end
  end

  describe "unused with blank and dotted keys" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => {"mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {"en" => {
        "a.b" => "dotted",
        "a" => {"b" => "nested"},
        "nested" => {"" => "Blank", "x" => "X"}
      }}.to_yaml,
      "app/a.rb" => 't("a.b")' + "\n" + 't("nested")'
    )

    it "remove-unused removes only the dotted key" do
      run_cmd("remove-unused", "-y")
      expect(YAML.load_file("config/locales/en.yml"))
        .to eq("en" => {"a" => {"b" => "nested"}, "nested" => {"" => "Blank", "x" => "X"}})
    end
  end
end
