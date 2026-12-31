# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Date and time formats" do
  let(:task) { I18n::Tasks::BaseTask.new }
  let(:mode) { "rails" }
  let(:strict) { true }
  let(:config) { {} }
  let(:files) { {} }
  let(:en) { {"title" => "Title"} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {
        "base_locale" => "en", "locales" => %w[en de], "search" => {"paths" => %w[app/], "mode" => mode, "strict" => strict},
        "ignore" => ["title"]
      }.merge(config).to_yaml,
      "config/locales/en.yml" => {"en" => en}.to_yaml,
      "config/locales/de.yml" => {"de" => {"title" => "Titel"}}.to_yaml
    }.merge(files)
  end

  def used_keys
    task.used_tree.leaves.map { |leaf| leaf.full_key(root: false) }
  end

  def keys_of(forest)
    forest.to_siblings.leaves.map { |leaf| leaf.full_key(root: true) }
  end

  def formats(*names)
    names.to_h { |name| [name, "%d"] }
  end

  describe "in Ruby" do
    let(:files) do
      {"app/helpers/dates_helper.rb" => <<~RUBY}
        module DatesHelper
          def dates(value, format, options)
            l(value, format: :plain)
            I18n.localize value, locale: :de, :format => :"quoted.nested"
            ::I18n.l(value.in_time_zone("UTC"), format: :top_level)
            time_tag(value, format: :tag)
            l(value, format: options ? :yes : :no)
            l(value, format: options ? "%d" : :only)
            # i18n-tasks-use l(value, format: :commented)

            l(value)
            l(value, format: nil)
            l(value, format: "%d %b")
            l(value, format: "text")
            l(value, format: format)
            l(value, format: :"\#{format}_dynamic")
            l(value, **options)
            l(format: :no_value)
            report.l(value, format: :other_receiver)
          end
        end
      RUBY
    end

    it "reads Symbol formats of l, localize and time_tag" do
      expect(used_keys).to match_array(
        %w[plain quoted.nested top_level tag yes no only commented].map { |format| "time.formats.#{format}" }
      )
    end

    it "keeps the format as written, to highlight it, and the key for dates" do
      occurrence = task.used_tree.leaves.find { |leaf| leaf.key == "plain" }.data[:occurrences].first
      expect(occurrence).to have_attributes(
        raw_key: "plain", plural: false, candidate_keys: %w[time.formats.plain date.formats.plain]
      )
    end

    context "with mode: ruby" do
      let(:mode) { "ruby" }

      it("reads them too") { expect(used_keys).to include("time.formats.plain", "time.formats.quoted.nested") }
    end
  end

  describe "in ERB" do
    let(:files) { {"app/views/a.html.erb" => "<p><%= l @post.date, format: :in_erb %></p>\n<%# i18n-tasks-use l(x, format: :in_comment) %>\n"} }
    let(:en) { {"date" => {"formats" => formats("in_erb", "in_comment")}, "time" => {"formats" => formats("in_erb", "in_comment")}} }

    it "reads them, and counts the formats for dates and for times as used" do
      expect(used_keys).to contain_exactly("time.formats.in_erb", "time.formats.in_comment")
      expect(keys_of(task.unused_locale_forest(locales: "en"))).to be_empty
    end
  end

  describe "in files read with the regexp scanner" do
    let(:files) do
      {
        "app/views/a.html.slim" => <<~SLIM,
          p = l @post.date, format: :no_parentheses
          p = link_to I18n.l(at(1, (2)), :format => :'nested.call'), root_path
          p title=l(@post.date,
              format: :next_line)
          = time_tag @post.date, class: "a", format: :"tag"
          / i18n-tasks-use l(x, format: :commented)
          / l(x, format: :disabled)
          p = l @post.date, format: "%d"
          p = l @post.date, format: :"\#{kind}_dynamic"
          = link_to l(@post.date), posts_path(format: :csv)
          = link_to (l @post.date), posts_path, format: :csv
          = label @post.date, format: :csv
          = report.l(@post.date, format: :csv)
        SLIM
        "app/views/b.html.haml" => "%p= l(@post.date, format: :in_haml)\n-# l(x, format: :disabled)\n",
        "app/assets/a.js" => "l(date, {format: format}); l(date, {format: 'csv'})"
      }
    end

    it "reads Symbol formats of the call itself" do
      expect(used_keys).to match_array(
        %w[no_parentheses nested.call next_line tag commented in_haml].map { |format| "time.formats.#{format}" }
      )
    end

    it "gives the position and the key for dates" do
      occurrence = task.used_tree.leaves.find { |leaf| leaf.key == "no_parentheses" }.data[:occurrences].first
      expect(occurrence).to have_attributes(
        line_num: 1, line_pos: 5, raw_key: "no_parentheses", plural: false,
        candidate_keys: %w[time.formats.no_parentheses date.formats.no_parentheses],
        candidate_chains: [%w[time.formats.no_parentheses], %w[date.formats.no_parentheses]]
      )
    end
  end

  describe "missing" do
    let(:files) do
      {
        "app/models/a.rb" => "l(x, format: :nowhere); l(x, format: :on_date); l(x, format: :on_time)\n" \
                             "l(x, format: :default); l(x, format: :short); l(x, format: :long)",
        "app/views/a.html.slim" => "= l x, format: :nowhere_slim\n= l x, format: :short\n"
      }
    end
    let(:en) { {"date" => {"formats" => formats("on_date")}, "time" => {"formats" => formats("on_time")}} }

    it "reports a format once per locale, if neither key exists and Rails does not provide it" do
      expect(keys_of(task.missing_locale_forest)).to match_array(
        %w[en.time.formats.nowhere en.time.formats.nowhere_slim
          de.time.formats.nowhere de.time.formats.nowhere_slim de.date.formats.on_date de.time.formats.on_time]
      )
    end

    context "when other code translates the format" do
      let(:files) { {"app/models/a.rb" => %(t("time.formats.short"))} }

      it("still reports it") { expect(keys_of(task.missing_locale_forest)).to include("en.time.formats.short") }
    end

    context "when the base locale has a format that Rails provides" do
      let(:en) { {"date" => {"formats" => formats("short")}} }

      it("compares the other locales with it") { expect(keys_of(task.missing_locale_forest)).to include("de.date.formats.short") }
    end
  end

  describe "unused" do
    let(:files) { {"app/models/a.rb" => "l(x, format: :both); l(x, format: kind)", "app/views/a.html.slim" => "= l x, format: :slim"} }
    let(:en) do
      {
        "date" => {"formats" => formats("both", "slim", "default", "short", "long", "month_kind"), "order" => %w[year month day],
                   "day_names" => %w[S M], "abbr_day_names" => %w[S M], "month_names" => [nil, "J"], "abbr_month_names" => [nil, "J"],
                   "own" => "Own"},
        "time" => {"formats" => formats("both", "slim", "default", "short", "long", "month_kind"), "am" => "am", "pm" => "pm"},
        "datetime" => {"distance_in_words" => {"half_a_minute" => "30s", "x_days" => {"one" => "1 day", "other" => "%{count} days"}},
                       "prompts" => {"year" => "Year"}, "relative" => {"past" => "%{time} ago"}, "own" => "Own"}
      }
    end
    let(:unused_formats) { %w[en.date.formats.short en.time.formats.short en.date.formats.month_kind en.time.formats.month_kind] }

    it "keeps both keys of a format, and the keys that Rails and I18n use themselves" do
      expect(keys_of(task.unused_locale_forest(locales: "en"))).to match_array(unused_formats + %w[en.date.own en.datetime.own])
    end

    context "with the app's own ignore_unused" do
      let(:config) { {"ignore_unused" => ["*.own"]} }

      it("adds to it") { expect(keys_of(task.unused_locale_forest(locales: "en"))).to match_array(unused_formats) }
    end

    context "with strict: false" do
      let(:strict) { false }

      it "keeps every format when one is in a variable" do
        expect(keys_of(task.unused_locale_forest(locales: "en"))).to match_array(%w[en.date.own en.datetime.own])
      end
    end

    context "with strict: false and an interpolated format" do
      let(:strict) { false }
      let(:files) { {"app/models/a.rb" => 'l(x, format: :"#{y}_kind"); l(x, format: "#{y} %b")'} } # rubocop:disable Lint/InterpolationCheck

      it "keeps the formats that match" do
        expect(keys_of(task.unused_locale_forest(locales: "en"))).to include("en.date.formats.both")
        expect(keys_of(task.unused_locale_forest(locales: "en"))).not_to include("en.date.formats.month_kind", "en.time.formats.month_kind")
      end
    end
  end

  describe "with an extension for the same method" do
    let(:config) { {"search" => {"paths" => %w[app/], "mode" => "rails", "extensions" => ["OwnLocalizeExtension"]}} }
    let(:files) { {"app/models/a.rb" => "l(:greeting, format: :short_name)"} }

    before do
      stub_const("OwnLocalizeExtension", Class.new(I18n::Tasks::Scanners::Extensions::TranslationMethod) { def messages = %i[l] })
    end

    it("asks the extension first") { expect(used_keys).to eq(%w[greeting]) }
  end
end
