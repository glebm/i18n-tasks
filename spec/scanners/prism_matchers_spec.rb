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

  # Its Prism port.
  class PrismOptionalTMatcher < I18n::Tasks::Scanners::PrismMatchers::TranslateMatcher
    def messages
      %i[optional_t]
    end

    def receivers
      ["I18nUtils"]
    end
  end

  # `it(".key")` and `It.it("key")`.
  class ItMatcher < I18n::Tasks::Scanners::PrismMatchers::TranslateMatcher
    def messages
      %w[it]
    end

    def receivers
      [nil, "It"]
    end
  end

  # A legacy matcher on Parser nodes that Prism cannot run.
  class LegacyMatcher < I18n::Tasks::Scanners::AstMatchers::BaseMatcher
    def convert_to_key_occurrences(_send_node, _method_name, location: nil)
      nil
    end
  end

  # `page_title(".title", scope: ...)` uses the key relative to the current action.
  class PageTitleMatcher < I18n::Tasks::Scanners::PrismMatchers::Extension
    def messages
      %i[page_title]
    end

    def match(node, _context)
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

  describe "translation calls" do
    let(:source) do
      <<~RUBY
        it("no_receiver")
        It.it("on_it")
        ::It.it("on_top_level_it")
        It.t("t_on_it")
        I18n.it("it_on_i18n")
        I18n.t("i18n_t")
        ::I18n.translate!(:top_level_i18n)
      RUBY
    end

    it "finds t, t!, translate and translate! without a receiver or on I18n" do
      expect(keys(source)).to eq(%w[i18n_t top_level_i18n])
    end

    it "finds the calls of TranslateMatcher subclasses" do
      expect(keys(source, extensions: %w[PrismExtensionsSpec::ItMatcher]))
        .to eq(%w[no_receiver on_it on_top_level_it i18n_t top_level_i18n])
    end

    it "reads dynamic keys of TranslateMatcher subclasses with search.strict: false, as of t" do
      source = <<~'RUBY'
        it("category.#{kind}.title")
        t("status.#{state}")
      RUBY

      expect(keys(source, extensions: %w[PrismExtensionsSpec::ItMatcher])).to eq([])
      expect(keys(source, extensions: %w[PrismExtensionsSpec::ItMatcher], strict: false))
        .to eq(["category.\#{kind}.title", "status.\#{state}"])
    end

    it "keeps the literal default: of TranslateMatcher subclasses for add-missing" do
      source = <<~RUBY
        it("greeting", default: "Hello")
        t("farewell", default: "Bye")
      RUBY

      occurrences = scan(source, extensions: %w[PrismExtensionsSpec::ItMatcher])
      expect(occurrences.to_h { |key, occurrence| [key, occurrence.default_arg] })
        .to eq("greeting" => "Hello", "farewell" => "Bye")
    end

    it "resolves relative keys of calls without a receiver only" do
      source = "it('.title')\nIt.it('.not_relative')\nI18n.t('.not_relative_either')\n"
      expect(keys(source, path: "app/views/events/show.html.erb.rb", extensions: %w[PrismExtensionsSpec::ItMatcher]))
        .to eq(%w[events.show.title not_relative not_relative_either])
    end

    it "is used in magic comments" do
      source = <<~RUBY
        # i18n-tasks-use it("from_comment")
        foo
      RUBY
      expect(keys(source, extensions: %w[PrismExtensionsSpec::ItMatcher])).to eq(%w[from_comment])
    end

    it "keeps the key as written for highlighting" do
      raw_keys = scan("I18n.t('.absolute')\nt('plain')\n").map { |key, occurrence| [key, occurrence.raw_key] }
      expect(raw_keys).to eq([%w[absolute .absolute], %w[plain plain]])
    end

    it "fails loudly when receivers is not an Array" do
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::TranslateMatcher) do
        def self.name = "BadReceiversMatcher"

        def messages = %i[it]

        def receivers = "It"
      end
      stub_const("PrismExtensionsSpec::BadReceiversMatcher", matcher)
      expect { keys("it('a')\n", extensions: %w[PrismExtensionsSpec::BadReceiversMatcher]) }
        .to raise_error(ArgumentError, /BadReceiversMatcher#receivers must return an Array/)
    end

    it "scans the arguments of calls on other receivers" do
      expect(keys('Service.translate(I18n.t("inner"))')).to eq(%w[inner])
    end

    it "warns that receiver_messages is not used" do
      expect(keys(source, receiver_messages: [[nil, :it]])).to eq(%w[i18n_t top_level_i18n])
      expect(warnings).to contain_exactly(a_string_including("receiver_messages is not used", "TranslateMatcher"))
    end

    it "keeps receiver_messages working in the Parser scanner" do
      Tempfile.create(["receivers", ".rb"]) do |file|
        file.write(source)
        file.flush
        receiver_messages = [nil, AST::Node.new(:const, [nil, :It])].product(%i[it])
        scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {receiver_messages: receiver_messages})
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

    it "ignores RailsModelMatcher in Ruby mode with a warning pointing to the Rails mode" do
      source = "User.human_attribute_name(:name)\nUser.model_name.human\n"
      expect(keys(source, prism: "ruby", ast_matchers: %w[I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher]))
        .to eq([])
      expect(warnings).to contain_exactly(a_string_including("RailsModelMatcher", 'prism: "rails"'))
    end

    it "warns about DefaultI18nSubjectMatcher in Ruby mode" do
      scan("1", prism: "ruby", ast_matchers: %w[I18n::Tasks::Scanners::AstMatchers::DefaultI18nSubjectMatcher])
      expect(warnings).to contain_exactly(a_string_including("DefaultI18nSubjectMatcher", 'prism: "rails"'))
    end

    it "warns about MessageReceiversMatcher subclasses and suggests TranslateMatcher" do
      source = "I18nUtils.optional_t('optional')\nI18n.t('regular')\n"
      expect(keys(source, ast_matchers: %w[PrismExtensionsSpec::OptionalTMatcher])).to eq(%w[regular])
      expect(warnings).to contain_exactly(
        a_string_including("PrismExtensionsSpec::OptionalTMatcher", "PrismMatchers::TranslateMatcher")
      )
    end

    it "runs the Prism port of a MessageReceiversMatcher subclass" do
      source = "I18nUtils.optional_t('optional')\noptional_t('no_receiver')\nI18n.t('regular')\n"
      expect(keys(source, extensions: %w[PrismExtensionsSpec::PrismOptionalTMatcher])).to eq(%w[optional regular])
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

    it "warns that Prism matchers are not run on files the Parser scanner reads in Prism mode" do
      Tempfile.create(["matchers", ".rb"]) do |file|
        file.write("# i18n-tasks-skip-prism\npage_title('a')\nt('b')\n")
        file.flush
        scanner = I18n::Tasks::Scanners::RubyScanner.new(
          config: {prism: "rails", ast_matchers: %w[PrismExtensionsSpec::PageTitleMatcher]}
        )
        expect(scanner.send(:scan_file, file.path).map(&:first)).to eq(%w[b])
      end
      expect(warnings).to contain_exactly(a_string_including("not run on files scanned with the whitequark/parser"))
    end

    it "still runs Prism extensions, with a deprecation warning pointing to search.extensions" do
      expect(keys("page_title('a')\n", ast_matchers: %w[PrismExtensionsSpec::PageTitleMatcher])).to eq(%w[a])
      expect(warnings).to contain_exactly(
        a_string_including("PrismExtensionsSpec::PageTitleMatcher", "deprecated", "`search.extensions`")
      )
    end

    it "runs a matcher listed in both search.extensions and ast_matchers once, without a warning" do
      config = {extensions: %w[PrismExtensionsSpec::PageTitleMatcher], ast_matchers: %w[PrismExtensionsSpec::PageTitleMatcher]}
      expect(keys("page_title('a')\n", **config)).to eq(%w[a])
      expect(warnings).to be_empty
    end
  end

  describe "search.extensions" do
    it "runs the Prism matchers listed" do
      expect(keys("page_title('a')\n", extensions: %w[PrismExtensionsSpec::PageTitleMatcher])).to eq(%w[a])
      expect(warnings).to be_empty
    end

    it "uses a class that is both a matcher and a key scope as both, with one instance" do
      both = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def messages = %i[cell_t]

        def match(node, _context)
          args, = arguments(node)
          translation(args.first) if args.first
        end

        def scopes(context)
          [["cells", *class_path(context, suffix: "_cell")]] if context.class_name&.end_with?("Cell")
        end
      end
      stub_const("PrismExtensionsSpec::CellExtension", both)
      source = <<~RUBY
        class EventCell
          def show
            cell_t(".title")
            t(".body")
          end
        end
      RUBY
      expect(keys(source, path: "app/cells/event_cell.rb", extensions: %w[PrismExtensionsSpec::CellExtension]))
        .to eq(%w[cells.event.title cells.event.body])
      scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {prism: "rails", extensions: %w[PrismExtensionsSpec::CellExtension]})
      expect(scanner.send(:prism_key_scopes).first).to be(scanner.send(:prism_extensions).first)
    end

    it "rejects a whitequark/parser matcher" do
      expect { keys("1", extensions: %w[PrismExtensionsSpec::LegacyMatcher]) }
        .to raise_error(ArgumentError, /search.extensions: PrismExtensionsSpec::LegacyMatcher must be a subclass of .*Extension/)
    end

    it "does not take a private helper named match or scopes for the extension method" do
      key_scope = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def scopes(context) = (match(context.file_path) ? [["x"]] : nil)

        private

        def match(path) = path&.start_with?("app/x/")
      end
      stub_const("PrismExtensionsSpec::HelperKeyScope", key_scope)
      expect(keys("foo\nt('.a')\n", path: "app/x/a.rb", extensions: %w[PrismExtensionsSpec::HelperKeyScope]))
        .to eq(%w[x.a])
    end

    it "rejects an extension that implements neither match nor scopes" do
      stub_const("PrismExtensionsSpec::EmptyExtension", Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension))
      expect { keys("1", extensions: %w[PrismExtensionsSpec::EmptyExtension]) }
        .to raise_error(ArgumentError, /must implement #match, #scopes or both/)
    end

    it "warns that the extensions are not used when Prism is not used" do
      Tempfile.create(["extensions", ".rb"]) do |file|
        file.write("page_title('a')\nt('b')\n")
        file.flush
        scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {extensions: %w[PrismExtensionsSpec::PageTitleMatcher]})
        expect(scanner.send(:scan_file, file.path).map(&:first)).to eq(%w[b])
      end
      expect(warnings).to contain_exactly(a_string_including("search.extensions", "only used with `prism:` set"))
    end

    it "can be added to with I18n::Tasks.add_extension" do
      extensions = I18n::Tasks::Configuration::DEFAULTS[:search][:extensions]
      I18n::Tasks.add_extension("PrismExtensionsSpec::PageTitleMatcher")
      I18n::Tasks.add_extension("PrismExtensionsSpec::PageTitleMatcher")
      expect(extensions).to eq(%w[PrismExtensionsSpec::PageTitleMatcher])
    ensure
      extensions.clear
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

  describe "context" do
    it "gives matchers the file, class, superclass and method around the call" do
      seen = []
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        define_method(:messages) { %i[record] }
        define_method(:match) do |_node, context|
          seen << [context.file_path, context.template?, context.rails?, context.class_name, context.class_path,
            context.superclass_name, context.method_name, context.private_method?]
          nil
        end
      end
      stub_const("PrismExtensionsSpec::ContextMatcher", matcher)
      source = <<~RUBY
        record
        module Admin
          class EventsController < Admin::BaseController
            record

            def show = record

            private

            def load = record
          end
        end
      RUBY
      scan(source, path: "app/controllers/admin/events_controller.rb",
        extensions: %w[PrismExtensionsSpec::ContextMatcher])
      path = "app/controllers/admin/events_controller.rb"
      class_path = %w[admin events_controller]
      expect(seen).to eq(
        [
          [path, false, true, nil, [], nil, nil, false],
          [path, false, true, "Admin::EventsController", class_path, "Admin::BaseController", nil, false],
          [path, false, true, "Admin::EventsController", class_path, "Admin::BaseController", "show", false],
          [path, false, true, "Admin::EventsController", class_path, "Admin::BaseController", "load", true]
        ]
      )
    end

    it "resolves models for matchers like the Rails rules do" do
      seen = []
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        define_method(:messages) { %i[record] }
        define_method(:match) do |node, context|
          model = context.model_key(node.receiver)
          seen << [model, context.model_ancestors(model), context.model_includes(model)]
          nil
        end
      end
      stub_const("PrismExtensionsSpec::ModelMatcher", matcher)
      source = <<~RUBY
        module Shop
          class Product < ApplicationRecord
            include ::Searchable
          end

          class Book < Product
            include Shop::Priced
            record
          end

          Book.record
        end
      RUBY
      scan(source, path: "app/models/shop/book.rb", extensions: %w[PrismExtensionsSpec::ModelMatcher])
      book = ["shop/book", ["shop/product"], %w[Shop::Priced Searchable]]
      expect(seen).to eq([book, book])
    end
  end

  describe "key scopes" do
    let(:source) do
      <<~RUBY
        t(".top")
        class EventCell
          def show = t(".in_cell")
        end
      RUBY
    end

    before do
      key_scope = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def scopes(context)
          return unless context.class_name == "EventCell"

          [["cells", *class_path(context, suffix: "_cell")]]
        end
      end
      stub_const("PrismExtensionsSpec::EventCellKeyScope", key_scope)
    end

    it "resolve relative keys before the built-in ones, in both modes" do
      config = {extensions: %w[PrismExtensionsSpec::EventCellKeyScope]}
      expect(keys(source, path: "app/views/events/show.rb", **config)).to eq(%w[events.show.top cells.event.in_cell])
      expect(keys(source, path: "app/views/events/show.rb", prism: "ruby", **config)).to eq(%w[cells.event.in_cell])
    end

    it "look up controller keys in the action, then the controller, as Rails does" do
      source = <<~RUBY
        module Admin
          class EventsController < ApplicationController
            def create = t(".created")
          end
        end
      RUBY
      results = scan(source, path: "app/controllers/admin/events_controller.rb")
      # Not admin.created: Rails never looks above the controller.
      expect(results.map { |_key, occurrence| occurrence.candidate_keys })
        .to eq([%w[admin.events.create.created admin.events.created]])
    end

    it "use the whole name of classes nested in a compact class or module" do
      component = <<~RUBY
        class Blog::TableComponent < ViewComponent::Base
          def call = t(".caption")

          class RowComponent < ViewComponent::Base
            def call = t(".cell")
          end
        end
      RUBY
      expect(keys(component, path: "app/components/blog/table_component.rb"))
        .to eq(%w[blog.table_component.caption blog.table_component.row_component.cell])

      controller = <<~RUBY
        module Decidim::Admin
          class EventsController < ApplicationController
            def create = t(".created")
          end
        end
      RUBY
      expect(scan(controller, path: "app/controllers/decidim/admin/events_controller.rb").map { |_, o| o.candidate_keys })
        .to eq([%w[decidim.admin.events.create.created decidim.admin.events.created]])
    end

    it "resolve keys in private methods of components, as ViewComponent does" do
      source = <<~RUBY
        class Blog::CardComponent < ViewComponent::Base
          private

          def label = t(".label")
        end
      RUBY
      expect(keys(source, path: "app/components/blog/card_component.rb")).to eq(%w[blog.card_component.label])
    end

    it "fail loudly for a result that is not scopes" do
      bad = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) { def scopes(_context) = "cells" }
      stub_const("PrismExtensionsSpec::BadKeyScope", bad)
      expect { keys(source, extensions: %w[PrismExtensionsSpec::BadKeyScope]) }
        .to raise_error(ArgumentError, /BadKeyScope#scopes must return nil or an Array/)
    end
  end

  describe "Prism matchers" do
    let(:matchers) { {extensions: %w[PrismExtensionsSpec::PageTitleMatcher]} }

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

    it "run after the translation calls and before the Rails rules" do
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def match(node, _context)
          translation("matched.#{node.name}")
        end
      end
      stub_const("PrismExtensionsSpec::AnyCallMatcher", matcher)
      source = "t('a')\nUser.human_attribute_name(:name)\nfoo\n"
      expect(keys(source, extensions: %w[PrismExtensionsSpec::AnyCallMatcher])).to eq(
        %w[a matched.human_attribute_name matched.foo]
      )
    end

    it "still visit the arguments of the calls they claim" do
      source = "page_title('outer', t('inner'))\n"
      expect(keys(source, extensions: %w[PrismExtensionsSpec::PageTitleMatcher])).to eq(%w[outer inner])
    end

    it "keep the keys of controller methods that the calls they claim call" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def create
            page_title(".title")
            notify
          end

          private

          def notify = flash[:notice] = t(".done")
        end
      RUBY
      notify_matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def messages = %i[notify]

        def match(_node, _context) = translation(".notified")
      end
      stub_const("PrismExtensionsSpec::NotifyMatcher", notify_matcher)
      expect(keys(source, path: "app/controllers/events_controller.rb",
        extensions: %w[PrismExtensionsSpec::NotifyMatcher PrismExtensionsSpec::PageTitleMatcher]))
        .to match_array(%w[events.create.title events.create.notified events.create.done])
    end

    it "treat false as no match" do
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def messages = %i[page_title]

        def match(node, _context) = node.receiver.nil? && translation("events.title")
      end
      stub_const("PrismExtensionsSpec::FalseMatcher", matcher)
      expect(keys("page_title\nFoo.page_title\n", extensions: %w[PrismExtensionsSpec::FalseMatcher]))
        .to eq(%w[events.title])
    end

    it "take string messages and symbol keys" do
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def messages = %w[page_title]

        def match(_node, _context) = translation(:"events.title")
      end
      stub_const("PrismExtensionsSpec::SymbolMatcher", matcher)
      expect(keys("page_title\n", extensions: %w[PrismExtensionsSpec::SymbolMatcher])).to eq(%w[events.title])
    end

    it "fail loudly when a matcher returns something other than matches" do
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def self.name = "BadMatcher"

        def messages = %i[page_title]

        def match(_node, _context) = "events.title"
      end
      stub_const("PrismExtensionsSpec::BadMatcher", matcher)
      expect { keys("page_title\n", extensions: %w[PrismExtensionsSpec::BadMatcher]) }
        .to raise_error(ArgumentError, /BadMatcher#match must return nil, false, a Match or an Array of Matches/)
    end

    it "fail loudly when messages are not method names" do
      matcher = Class.new(I18n::Tasks::Scanners::PrismMatchers::Extension) do
        def self.name = "BadMessagesMatcher"

        def messages = :page_title

        def match(_node, _context) = nil
      end
      stub_const("PrismExtensionsSpec::BadMessagesMatcher", matcher)
      expect { keys("page_title\n", extensions: %w[PrismExtensionsSpec::BadMessagesMatcher]) }
        .to raise_error(ArgumentError, /BadMessagesMatcher#messages must return nil or an Array of method names/)
    end

    it "reject keys that are not strings and candidate keys of relative keys" do
      matcher = I18n::Tasks::Scanners::PrismMatchers::Extension.new(scanner: nil)
      expect { matcher.send(:translation, 1) }.to raise_error(ArgumentError, /must be a String or Symbol/)
      expect { matcher.send(:translation, ".title", candidate_keys: "title") }
        .to raise_error(ArgumentError, /candidate keys are not supported/)
    end
  end
end
