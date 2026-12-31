# frozen_string_literal: true

require "spec_helper"

# The commands read each file and scan the source once. On large apps, reading a locale's files again for each key,
# or parsing the source once per scan, costs more than the rest of the command.
RSpec.describe "Reads and scans" do
  let(:task) { I18n::Tasks::BaseTask.new }

  describe "unused" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en",
        "locales" => %w[en es],
        "search" => {"paths" => ["app/"]}
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {"used" => "Used", "unused" => "Unused"}}.to_yaml,
      "config/locales/es.yml" => {"es" => {"used" => "Usado", "unused" => "No usado"}}.to_yaml,
      "app/views/example.html.erb" => %(<%= t("used") %>\n),
      "app/models/example.rb" => %(I18n.t("used")\n)
    )

    it "finds the used keys once for all the locales" do
      expect(task).to receive(:used_key_tree).once.and_call_original

      unused_key_names = task.unused_locale_forest.to_siblings.key_names(root: true)

      expect(unused_key_names).to contain_exactly("en.unused", "es.unused")
    end
  end

  describe "unused, with plural keys of a locale that is not configured" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"]}}.to_yaml,
      # `en-GB` keys in `en.yml`, with no `en-GB.yml` and no such plural forms in `en`
      "config/locales/en.yml" => {
        "en" => {"title" => "Title"},
        "en-GB" => {"colours" => {"one" => "%{count} colour", "other" => "%{count} colours"}}
      }.to_yaml,
      "app/views/example.html.erb" => "<%= t(\"title\") %> <%= t(\"colours\", count: 2) %>\n"
    )

    it "does not read the locale's files again" do
      expect(task.data).not_to receive(:[]).with("en-GB")
      allow(task.data).to receive(:[]).and_call_original
      task.unused_locale_forest.to_siblings
    end
  end

  describe "unused, with a candidate key of a locale that is not configured that references a plural form" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en],
                                  "search" => {"paths" => ["app/"], "mode" => "rails"}}.to_yaml,
      # `en-GB` keys in `en.yml`, with no `en-GB.yml`
      "config/locales/en.yml" => {
        "en" => {"title" => "Title"},
        "en-GB" => {"activerecord" => {"attributes" => {"location" => {"colours" => :"labels.colours.one"}}},
                    "labels" => {"colours" => {"one" => "colour", "other" => "colours"}}}
      }.to_yaml,
      "app/views/example.html.erb" => "<%= t(\"title\") %> <%= Location.human_attribute_name(:colours) %>\n"
    )

    it "looks the plural group up without reading the locale's files again" do
      expect(task.data).not_to receive(:[]).with("en-GB")
      allow(task.data).to receive(:[]).and_call_original
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
    end
  end

  describe "missing" do
    it "finds the used keys once for all the locales" do
      allow(task).to receive(:scanner).and_return(double(keys: [])) # rubocop:disable RSpec/VerifiedDoubles
      expect(task).to receive(:used_key_tree).once.and_call_original

      task.missing_used_locale_forest(%w[en es])
    end
  end

  describe "missing, with Prism in Rails mode" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en],
                                  "search" => {"paths" => ["app/"], "mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"activerecord" => {"attributes" => {"location" => {"name" => "Name"}}}}}.to_yaml,
      "app/models/location.rb" => "class Location < ApplicationRecord\n  def label = human_attribute_name(:name)\nend\n",
      "app/models/datacenter.rb" => "class Datacenter < Location\nend\n",
      "app/views/datacenters/show.html.erb" => "<%= Datacenter.human_attribute_name(:name) %>\n"
    )

    it "collects the model hierarchy once for the Ruby and the ERB scans" do
      expect(I18n::Tasks::Scanners::PrismScanners::ModelHierarchy).to receive(:new).once.and_call_original

      task.missing_locale_forest(locales: ["en"]).to_siblings
    end
  end

  describe "used keys, with models that need the model hierarchy" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en", "locales" => %w[en],
        "search" => {"paths" => ["app/"], "mode" => "rails"}
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {}}.to_yaml,
      "app/models/animal.rb" => <<~RUBY,
        class Animal < Being
          # i18n-tasks-use t("magic")
          validates :name, format: {with: /a/, message: :odd_name}
          def label = I18n.t("label")
        end
      RUBY
      "app/models/being.rb" => "class Being < ApplicationRecord\nend\n",
      "app/models/cat.rb" => "class Cat < Animal\n  validates :name, presence: true\nend\n",
      "app/services/greeter.rb" => "class Greeter\n  def call = I18n.t('hello')\nend\n"
    )

    # Without the texts that may override those of Rails, e.g. for `presence: true`
    def used_keys(scanner)
      scanner.keys.reject { |key| key.occurrences.all?(&:optional_chains) }
    end

    it "parses only the files that need it again, and finds each usage once" do
      parsed = Hash.new(0)
      allow(Prism).to receive(:parse).and_wrap_original do |original, source, **options|
        parsed[source[/class (\w+)/, 1]] += 1
        original.call(source, **options)
      end
      scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {paths: ["app/"], only: ["*.rb"], mode: "rails", strict: true})
      keys = used_keys(scanner)

      expect(keys.map(&:key)).to eq(%w[magic activerecord.errors.models.animal.attributes.name.odd_name label hello])
      expect(keys.map { |key| key.occurrences.size }).to eq([1, 1, 1, 1])
      expect(keys[1].occurrences.first.candidate_chains.map(&:first)).to eq(
        %w[activerecord.errors.models.animal.attributes.name.odd_name activerecord.errors.models.cat.attributes.name.odd_name]
      )
      expect(parsed.except(nil)).to eq("Animal" => 2, "Being" => 1, "Cat" => 1, "Greeter" => 1)
    end

    it "takes the classes of files that the scanner does not read" do
      scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {paths: ["app/"], only: ["*/animal.rb"], mode: "rails", strict: true})

      expect(used_keys(scanner).map(&:key)).to eq(%w[magic activerecord.errors.models.animal.attributes.name.odd_name label])
    end

    it "scans only the files that a subclass of the scanner traverses" do
      subclass = Class.new(I18n::Tasks::Scanners::RubyScanner) do
        def traverse_files(&) = find_files.reverse.reject { |path| path.end_with?("greeter.rb") }.map(&)
      end
      scanner = subclass.new(config: {paths: ["app/"], only: ["*.rb"], mode: "rails", strict: true})

      expect(used_keys(scanner).map(&:key)).to eq(%w[magic activerecord.errors.models.animal.attributes.name.odd_name label])
    end
  end
end
