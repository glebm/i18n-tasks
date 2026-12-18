# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Stored locale trees" do
  # The commands read the stored locale trees without copying them, and build what they write from copies. Nothing they
  # do to those copies (set values, adopt them under locale roots, select or remove keys) may reach the stored trees:
  # before each write, the stored trees must still be what the files hold.
  describe "Commands and the stored locale trees" do
    let(:config) { {"base_locale" => "en", "locales" => %w[en de]} }

    in_test_app do
      {
        "config/i18n-tasks.yml" => config.to_yaml,
        "config/locales/en.yml" => {"en" => {"a" => "A", "b" => "B", "ref" => :a,
                                             "items" => {"one" => "Item", "other" => "Items"}}}.to_yaml,
        "config/locales/de.yml" => {"de" => {"a" => "DE A", "extra" => "DE X", "items" => {"other" => "DE"}}}.to_yaml,
        "app/models/x.rb" => "t('a'); t('used.missing'); t('items', count: 2)"
      }
    end

    # The trees the task holds for each locale it has read, as nested hashes with each leaf's data.
    def stored(task)
      stored_locale_trees(task).to_h do |locale, tree|
        [locale, tree.leaves.map { |node| [node.full_key(root: true), node.value, node.data.except(:path)] }]
      end
    end

    # What a fresh read of the files gives for the same locales.
    def fresh(task)
      reader = I18n::Tasks::BaseTask.new.data
      stored_locale_trees(task).keys.to_h do |locale|
        [locale, reader.get(locale).leaves.map { |node| [node.full_key(root: true), node.value, node.data.except(:path)] }]
      end
    end

    # Runs the command, and checks the stored trees against the files before every write and at the end.
    def run_and_check(*args)
      tasks = []
      allow(I18n::Tasks::BaseTask).to receive(:new).and_wrap_original { |original, *a, **kw| original.call(*a, **kw).tap { |t| tasks << t } }
      checks = 0
      %i[set write].each do |writer|
        allow_any_instance_of(I18n::Tasks::Data::FileSystem).to receive(writer).and_wrap_original do |original, *a| # rubocop:disable RSpec/AnyInstance
          task = tasks.find { |t| t.data.equal?(original.receiver) }
          expect(stored(task)).to eq(fresh(task)), "stored trees changed before #{writer}"
          checks += 1
          original.call(*a)
        end
      end
      out = TestCodebase.run_cmd(*args)
      # Without writes, the stored trees must still be what the files hold at the end
      tasks.dup.each { |task| expect(stored(task)).to eq(fresh(task)) } if checks.zero?
      [out, checks]
    end

    it "health" do
      _, checks = run_and_check("health")
      expect(checks).to eq 0
    end

    it "add-missing, with %{key}" do
      _, checks = run_and_check("add-missing", "-v", "X %{key}")
      expect(checks).to be_positive
      expect(YAML.load_file("config/locales/de.yml")["de"]).to include("b" => "X de.b")
    end

    it "prune" do
      _, checks = run_and_check("prune", "--confirm")
      expect(checks).to be_positive
      expect(YAML.load_file("config/locales/de.yml")["de"]).not_to include("extra")
    end

    it "mv" do
      _, checks = run_and_check("mv", "a", "z")
      expect(checks).to be_positive
      expect(YAML.load_file("config/locales/de.yml")["de"]).to include("z" => "DE A")
    end

    it "remove-unused" do
      _, checks = run_and_check("remove-unused", "-y")
      expect(checks).to be_positive
      expect(YAML.load_file("config/locales/en.yml")["en"]).not_to include("b")
    end
  end

  # `locale_tree_view` hands out the stored trees without copying them, so the commands that read through it
  # must neither change them nor return nodes that share state with them.
  describe "Commands reading the stored locale trees" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de],
                                  "data" => {"read" => %w[config/locales/all.yml]}}.to_yaml,
      "config/locales/all.yml" => {
        "en" => {"same" => "OK", "greet" => "Hi %{name}", "scoped" => "In %{scope}",
                 "items" => {"one" => "%{count} item", "other" => "%{count} items"},
                 "things" => {"one" => "%{count} thing", "other" => "%{count} things"}, "only_en" => "Only"},
        "de" => {"same" => "OK", "greet" => "Hallo %{nom}", "scoped" => "In %{scope}",
                 "items" => {"one" => "ein Element", "other" => "Elemente"},
                 "things" => {"other" => "%{count} Dinge"}},
        "en-GB" => {"same" => "OK"}
      }.to_yaml
    )

    def change_everything!(result)
      result = result.to_siblings if result.is_a?(I18n::Tasks::Data::LocaleForest)
      result.nodes do |node|
        node.data[:changed] = true
        node.value = "changed" if node.leaf?
      end
    end

    it "leaves them unchanged, and returns nothing that shares state with them" do
      before = stored_nodes_snapshot(task)
      results = [
        # `.to_siblings` is what the deprecated Siblings adapters (`eq_base_keys`, `missing_keys`, ...) return
        task.eq_base_locale_forest, task.eq_base_locale_forest.to_siblings,
        task.equal_values_keys("de", task.locale_tree_view("en")),
        task.inconsistent_interpolations_locale_forest, task.inconsistent_interpolations_locale_forest.to_siblings,
        task.reserved_interpolations_locale_forest, task.reserved_interpolations_locale_forest.to_siblings,
        task.missing_locale_forest(types: %i[diff]), task.missing_locale_forest(types: %i[plural]),
        task.missing_locale_forest.to_siblings,
        task.missing_diff_keys("de")
      ]
      expect(results.map { |result| (result.try(:to_siblings) || result).leaves.count }).to all(be_positive)
      results.each { |result| change_everything!(result) }
      expect(stored_nodes_snapshot(task)).to eq(before)
    end
  end
end
