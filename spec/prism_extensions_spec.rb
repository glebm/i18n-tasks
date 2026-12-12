# frozen_string_literal: true

require "spec_helper"
require "tempfile"

# Matchers used by the specs below, as they would be defined in a project.
module PrismExtensionsSpec
  # A legacy matcher like the ones in real projects, e.g. for `I18nUtils.optional_t(key)`.
  class OptionalTMatcher < I18n::Tasks::Scanners::AstMatchers::MessageReceiversMatcher
    def initialize(scanner:)
      super(scanner: scanner, receivers: [AST::Node.new(:const, [nil, :I18nUtils])], message: :optional_t)
    end
  end

  # A legacy matcher on Parser nodes that Prism cannot run.
  class LegacyMatcher < I18n::Tasks::Scanners::AstMatchers::BaseMatcher
    def convert_to_key_occurrences(_send_node, _method_name, location: nil)
      nil
    end
  end

  # `page_title(".title", scope: ...)` uses the key relative to the current action.
  class PageTitleMatcher < I18n::Tasks::Scanners::PrismMatchers::BaseMatcher
    def messages
      %i[page_title]
    end

    def match(node)
      return unless node.receiver.nil?

      args, keywords = arguments(node)
      key = literal_string(args.first)
      translation(key, options: keywords.slice("scope")) if key
    end
  end
end

RSpec.describe "Prism scanner extensions" do
  before { I18n::Tasks::Scanners::RubyScanner.warned.clear }
  around { |example| silence_stderr { example.run } }

  def scan(source, path: "app/models/event.rb", **config)
    results = Prism.parse(source, **I18n::Tasks::Scanners::RubyScanner::PRISM_PARSE_OPTIONS)
    I18n::Tasks::Scanners::RubyScanner.new(config: {prism: "rails", **config})
      .send(:process_prism_results, path, results)
  end

  def keys(source, **config)
    scan(source, **config).map(&:first)
  end

  def warnings
    I18n::Tasks::Scanners::RubyScanner.warned.to_a
  end

  describe "receiver_messages" do
    let(:source) do
      <<~RUBY
        it("no_receiver")
        It.it("on_it")
        It.t("t_on_it")
        I18n.it("it_on_i18n")
        I18n.t("i18n_t")
      RUBY
    end

    it "is read from constant names" do
      expect(keys(source, receiver_messages: [[nil, :it], ["It", "it"]])).to eq(%w[no_receiver on_it])
    end

    it "is read from Parser nodes" do
      receiver_messages = [nil, AST::Node.new(:const, [nil, :It])].product(%i[it])
      expect(keys(source, receiver_messages: receiver_messages)).to eq(%w[no_receiver on_it])
    end

    it "keeps the default translation calls when not set" do
      expect(keys(source)).to eq(%w[i18n_t])
    end

    it "matches a constant as written" do
      source = <<~RUBY
        I18n.t("plain")
        ::I18n.t("top_level")
        Foo::Bar.t("namespaced")
        ::Foo::Bar.t("top_level_namespaced")
      RUBY
      expect(keys(source, receiver_messages: [["::I18n", :t], ["Foo::Bar", :t]])).to eq(%w[top_level namespaced])
    end

    it "resolves relative keys of calls without a receiver" do
      source = "it('.title')\nIt.it('.not_relative')\n"
      expect(keys(source, path: "app/views/events/show.html.erb.rb", receiver_messages: [[nil, :it], ["It", :it]]))
        .to eq(%w[events.show.title not_relative])
    end

    it "is used in magic comments" do
      source = <<~RUBY
        # i18n-tasks-use it("from_comment")
        foo
      RUBY
      expect(keys(source, receiver_messages: [[nil, :it]])).to eq(%w[from_comment])
    end

    it "scans the arguments of calls on other receivers" do
      expect(keys('Service.translate(I18n.t("inner"))')).to eq(%w[inner])
    end

    it "warns about and ignores receivers that are not constants" do
      receiver_messages = [[AST::Node.new(:send, [nil, :helpers]), :t], [nil, :t]]
      expect(keys(%(helpers.t("a")\nt("b")), receiver_messages: receiver_messages)).to eq(%w[b])
      expect(warnings).to contain_exactly(a_string_including("receiver_messages", "ignores this entry"))
    end

    it "is honoured by the Parser scanner when given as constant names" do
      Tempfile.create(["receivers", ".rb"]) do |file|
        file.write(source)
        file.flush
        scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {receiver_messages: [[nil, "it"], ["It", :it]]})
        expect(scanner.send(:scan_file, file.path).map(&:first)).to eq(%w[no_receiver on_it])
      end
    end
  end

  describe "ast_matchers" do
    it "does not warn about built-in matchers the Rails mode handles" do
      source = "User.human_attribute_name(:name)\n"
      matchers = %w[I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher
        I18n::Tasks::Scanners::AstMatchers::DefaultI18nSubjectMatcher]
      expect(keys(source, ast_matchers: matchers)).to eq(%w[activerecord.attributes.user.name])
      expect(warnings).to be_empty
    end

    it "uses the Prism RailsModelMatcher for the legacy one in Ruby mode" do
      source = <<~RUBY
        User.human_attribute_name(:name)
        Foo::Bar.human_attribute_name("status.active")
        Foo::Bar.model_name.human(count: 2)
        User.model_name.human
        user.human_attribute_name(:skipped)
      RUBY
      results = scan(source, prism: "ruby", ast_matchers: %w[I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher])
      expect(results.map { |_key, occurrence| occurrence.candidate_keys }).to eq(
        [
          %w[activerecord.attributes.user.name attributes.name],
          %w[activerecord.attributes.foo/bar/status.active],
          %w[activerecord.models.foo/bar.other activerecord.models.foo/bar],
          %w[activerecord.models.user.one activerecord.models.user]
        ]
      )
      expect(warnings).to be_empty
    end

    it "finds the same keys with the Prism RailsModelMatcher as with the Rails mode" do
      source = <<~RUBY
        User.human_attribute_name(:name)
        Admin::User.model_name.human(count: :other)
        Admin::User.model_name.human(count: 1)
        Admin::User.model_name.human(count: :one)
        Admin::User.model_name.human(count: users.size)
      RUBY
      ruby = scan(source, prism: "ruby", ast_matchers: %w[I18n::Tasks::Scanners::PrismMatchers::RailsModelMatcher])
      rails = scan(source, prism: "rails")
      expect(ruby.map { |_key, occurrence| occurrence.candidate_keys })
        .to eq(rails.map { |_key, occurrence| occurrence.candidate_keys })
    end

    it "warns about DefaultI18nSubjectMatcher in Ruby mode" do
      scan("1", prism: "ruby", ast_matchers: %w[I18n::Tasks::Scanners::AstMatchers::DefaultI18nSubjectMatcher])
      expect(warnings).to contain_exactly(a_string_including("DefaultI18nSubjectMatcher", 'prism: "rails"'))
    end

    it "reads the receivers and message of MessageReceiversMatcher subclasses" do
      source = "I18nUtils.optional_t('optional')\nI18n.t('regular')\n"
      expect(keys(source, ast_matchers: %w[PrismExtensionsSpec::OptionalTMatcher])).to eq(%w[optional regular])
      expect(warnings).to be_empty
    end

    it "warns about and ignores Parser matchers" do
      expect(keys("I18n.t('a')", ast_matchers: %w[PrismExtensionsSpec::LegacyMatcher])).to eq(%w[a])
      expect(warnings).to contain_exactly(
        a_string_including("PrismExtensionsSpec::LegacyMatcher", "ignored by the Prism scanner")
      )
    end

    it "warns once per message" do
      2.times { scan("1", ast_matchers: %w[PrismExtensionsSpec::LegacyMatcher]) }
      expect(warnings.size).to eq(1)
    end

    it "warns about and skips Prism matchers when Prism is not used" do
      Tempfile.create(["matchers", ".rb"]) do |file|
        file.write("page_title('a')\nt('b')\n")
        file.flush
        scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {ast_matchers: %w[PrismExtensionsSpec::PageTitleMatcher]})
        expect(scanner.send(:scan_file, file.path).map(&:first)).to eq(%w[b])
      end
      expect(warnings).to contain_exactly(a_string_including("only used with `prism:` set"))
    end
  end

  it "keeps candidate keys of calls in before_action methods" do
    source = <<~RUBY
      class EventsController < ApplicationController
        before_action :load_event

        def show; end

        private

        def load_event
          Event.human_attribute_name(:title)
        end
      end
    RUBY
    results = scan(source, path: "app/controllers/events_controller.rb")
    expect(results.map { |_key, occurrence| occurrence.candidate_keys }.uniq)
      .to eq([%w[activerecord.attributes.event.title attributes.title]])
  end

  describe "Prism matchers" do
    let(:matchers) { {ast_matchers: %w[PrismExtensionsSpec::PageTitleMatcher]} }

    it "resolve relative keys, scope and magic comments" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def show
            page_title(".title")
            page_title("title", scope: [:events, :seo])
            something.page_title("other_receiver")
          end

          def index
            # i18n-tasks-use page_title(".from_comment")
            load_events
          end
        end
      RUBY
      expect(keys(source, path: "app/controllers/events_controller.rb", **matchers)).to eq(
        %w[events.show.title events.seo.title events.index.from_comment]
      )
    end

    it "are not consulted for calls the built-in rules handle" do
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::BaseMatcher) do
        def match(node)
          translation("matched.#{node.name}")
        end
      end
      stub_const("PrismExtensionsSpec::AnyCallMatcher", matcher)
      source = "t('a')\nUser.human_attribute_name(:name)\nfoo\n"
      expect(keys(source, ast_matchers: %w[PrismExtensionsSpec::AnyCallMatcher])).to eq(
        %w[a activerecord.attributes.user.name matched.foo]
      )
    end
  end
end
