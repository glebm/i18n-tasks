# frozen_string_literal: true

require "spec_helper"

# Keys whose segments are blank or contain a dot are found as themselves, not as their parent or as nested keys.
RSpec.describe "Commands with blank and dotted key segments" do
  delegate :run_cmd, to: :TestCodebase
  let(:task) { I18n::Tasks::BaseTask.new }

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
      "config/locales/en.yml" => {"en" => {
        "blank" => {"" => "hello %{object}", "safe" => "OK %{name}"},
        "same" => {"" => "Same"},
        "a.b" => "dotted %{x}",
        "a" => {"b" => "nested %{y}"}
      }}.to_yaml,
      "config/locales/de.yml" => {"de" => {
        "blank" => {"" => "hallo %{objekt}", "safe" => "OK %{name}"},
        "same" => {"" => "Same"},
        "a.b" => "punktiert",
        "a" => {"b" => "verschachtelt %{y}"}
      }}.to_yaml
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  it "check-consistent-interpolations reports exactly the inconsistent keys" do
    expect(YAML.load(run_cmd("check-consistent-interpolations", "-fyaml")))
      .to eq("de" => {"blank" => {"" => "hallo %{objekt}"}, "a.b" => "punktiert"})
  end

  it "eq-base reports exactly the keys with the same value" do
    expect(YAML.load(run_cmd("eq-base", "-fyaml")))
      .to eq("de" => {"blank" => {"safe" => "OK %{name}"}, "same" => {"" => "Same"}})
  end

  it "missing reports no keys" do
    expect(YAML.load(run_cmd("missing", "-fyaml"))).to eq({})
  end

  describe "a dotted key without a nested key of the same name" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"a.b" => "dotted", "a" => {"c" => "nested"}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"a.b" => "punktiert", "a" => {"c" => "verschachtelt"}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "missing finds it in the other locale" do
      expect(YAML.load(run_cmd("missing", "-fyaml"))).to eq({})
    end
  end

  describe "a blank top-level key" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"" => "Blank", "title" => "Title"}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"title" => "Titel"}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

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

    it "eq-base does not ignore it" do
      File.write("config/locales/de.yml", {"de" => {"" => "Blank", "title" => "Titel"}}.to_yaml)
      expect(YAML.load(run_cmd("eq-base", "-fyaml"))).to eq("de" => {"" => "Blank"})
    end
  end

  describe "a blank key next to a used key" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "ignore_unused" => ["other.*"]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"nested" => {"" => "Blank", "used" => "Used"}}}.to_yaml,
        "app/a.rb" => 't("nested.used")'
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "remove-unused keeps the used key" do
      run_cmd("remove-unused", "-y")
      expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"nested" => {"used" => "Used"}})
    end
  end

  describe "blank keys piped from unused -f keys into data-remove -f keys" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"]}}.to_yaml,
        "config/locales/en.yml" => {"en" => {
          "" => "Top", "nested" => {"" => "Blank", "used" => "Used"}, "title" => "Title"
        }}.to_yaml,
        "app/a.rb" => 't("nested.used"); t("title")'
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "remove only the blank keys" do
      unused = run_cmd("unused", "-fkeys")
      expect(unused.split("\n")).to contain_exactly("en.", "en.nested.")
      run_cmd("data-remove", "-fkeys", "-S", unused)
      expect(YAML.load_file("config/locales/en.yml"))
        .to eq("en" => {"nested" => {"used" => "Used"}, "title" => "Title"})
    end
  end

  describe "a key and a key under it in data-remove -f keys input" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"a" => {"b" => "B", "c" => "C"}, "title" => "Title"}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    ["en.a.b en.a", "en.a en.a.b"].each do |keys|
      it "remove the whole parent for #{keys.inspect}" do
        run_cmd("data-remove", "-fkeys", "-S", keys)
        expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {"title" => "Title"})
      end
    end
  end

  describe "flat dotted keys in data-remove input" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"common" => {"save" => "Save", "cancel" => "Cancel"}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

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
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"a" => {"b" => "nested"}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"a.b" => "punktiert", "a" => {"b" => "verschachtelt"}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "prune removes it" do
      run_cmd("prune", "-y")
      expect(YAML.load_file("config/locales/de.yml")).to eq("de" => {"a" => {"b" => "verschachtelt"}})
    end
  end

  describe "explicit 0 and 1 plural forms" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"x" => {"0" => "none", "one" => "one", "other" => "many"}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"x" => {"one" => "eins", "other" => "viele"}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "missing reports a missing explicit form" do
      expect(task.missing_keys(types: %w[diff]).key_names(root: true)).to eq ["de.x.0"]
    end
  end

  describe "plural groups under blank and dotted keys" do
    around do |ex|
      plural = {"one" => "%{count} thing", "other" => "%{count} things"}
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"" => plural, "nested" => {"" => plural}, "a.b" => plural}}.to_yaml,
        "config/locales/de.yml" => {"de" => {
          "" => {"one" => "eins"}, "nested" => {"" => {"one" => "eins"}}, "a.b" => {"one" => "eins"}
        }}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "missing reports each group under its own key" do
      expect(YAML.load(run_cmd("missing", "-fyaml"))).to eq(
        "de" => {"" => {"one" => "eins"}, "nested" => {"" => {"one" => "eins"}}, "a.b" => {"one" => "eins"}}
      )
    end

    it "missing finds the plural forms the group has" do
      expect(task.missing_keys(types: %w[diff]).key_names(root: true)).to be_empty
    end
  end

  describe "with empty mappings" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de]}.to_yaml,
        "config/locales/en.yml" => {"en" => {"section" => {"title" => "Hello %{name}"}, "empty" => {}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"section" => {}, "empty" => {}}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "eq-base does not report them as equal values" do
      expect(YAML.load(run_cmd("eq-base", "-fyaml"))).to eq({})
    end

    it "check-consistent-interpolations does not report them" do
      expect(YAML.load(run_cmd("check-consistent-interpolations", "-fyaml"))).to eq({})
    end
  end

  describe "unused with blank and dotted keys" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en]}.to_yaml,
        "config/locales/en.yml" => {"en" => {
          "a.b" => "dotted",
          "a" => {"b" => "nested"},
          "nested" => {"" => "Blank", "x" => "X"}
        }}.to_yaml,
        "app/a.rb" => 't("a.b")' + "\n" + 't("nested")'
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    # I18n looks `t("a.b")` up as `a: {b: }`: it never finds the dotted key.
    it "reports a dotted key that is used only as a nested key" do
      expect(YAML.load(run_cmd("unused", "-fyaml"))).to eq("en" => {"a.b" => "dotted"})
    end

    it "remove-unused removes only the dotted key" do
      run_cmd("remove-unused", "-y")
      expect(YAML.load_file("config/locales/en.yml"))
        .to eq("en" => {"a" => {"b" => "nested"}, "nested" => {"" => "Blank", "x" => "X"}})
    end
  end

  describe "reading the stored trees" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en de],
          "ignore_eq_base" => {"all" => ["ignored.*"]},
          "ignore_inconsistent_interpolations" => ["ignored.*"]
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {"a" => {"same" => "Same", "var" => "%{x}"}, "ignored" => {"x" => "X"}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"a" => {"same" => "Same", "var" => "%{y}"}, "ignored" => {"x" => "X"}}}.to_yaml,
        "app/a.rb" => "t(\"a.same\")\nt(\"ignored.\#{x}\")"
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    def keys(forest)
      forest.keys.map { |locale, path, _| "#{locale}.#{path}" }
    end

    def expect_no_key_on_stored_nodes
      %w[en de].each do |locale|
        task.data[locale].nodes { |node| expect(node.instance_variable_get(:@full_key)).to be_nil, node.key }
      end
    end

    # A key memoized on every stored node costs too much memory on large apps
    it "eq-base and check-consistent-interpolations keep no key on the stored nodes" do
      expect(keys(task.eq_base_locale_forest)).to eq ["de.a.same"]
      expect(keys(task.inconsistent_interpolations_locale_forest)).to eq ["de.a.var"]
      expect_no_key_on_stored_nodes
    end

    it "missing keeps no key on the stored nodes" do
      expect(keys(task.missing_locale_forest)).to eq []
      expect_no_key_on_stored_nodes
    end

    it "unused keeps no key on the stored nodes" do
      expect(keys(task.unused_locale_forest(strict: true))).to contain_exactly("en.a.var", "en.ignored.x", "de.a.var", "de.ignored.x")
      expect(keys(task.unused_locale_forest(strict: false))).to contain_exactly("en.a.var", "de.a.var")
      expect_no_key_on_stored_nodes
    end
  end
end
