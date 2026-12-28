# frozen_string_literal: true

require "spec_helper"

# Extensions as written for i18n-tasks 1.3: subclasses of the classes in PrismExtensions, whose #match gets a
# Prism::CallNode. They work until i18n-tasks 2.0. The keys expected here are those that 1.3.0 finds.
module PrismExtensionsCompatibilitySpec
  Old = I18n::Tasks::Scanners::PrismExtensions
  New = I18n::Tasks::Scanners::Extensions

  class OldTitle < Old::Extension
    def messages = %i[page_title]

    def match(node, _context)
      return unless node.is_a?(Prism::CallNode) && constant_name(node.receiver) == "Seo::Page"

      args, keywords = arguments(node, strict: strict?)
      key = literal_string(args.first)
      translation(key, options: keywords.slice("scope")) if key
    end
  end

  class NewTitle < New::Extension
    def messages = %i[page_title]

    def match(call, _context)
      return unless call.receiver&.constant_name == "Seo::Page"

      key = literal_string(call.arguments(strict: strict?).first)
      translation(key, options: call.keywords(strict: strict?).slice("scope")) if key
    end
  end

  class OldModel < Old::Extension
    def messages = %i[enum_label]

    def match(node, context)
      model = context.model_key(node.arguments.arguments.first)
      translation("enums.#{model}") if model
    end
  end

  class NewModel < New::Extension
    def messages = %i[enum_label]

    def match(call, context)
      model = call.argument(0) && context.model_key(call.argument(0))
      translation("enums.#{model}") if model
    end
  end

  class OldIt < Old::TranslationMethod
    def messages = %i[it]

    def receivers = [nil, "It"]

    # Reads the node, and calls the built-in #match with it
    def match(node, context)
      super unless node.arguments.arguments.size > 2
    end
  end

  class NewIt < New::TranslationMethod
    def messages = %i[it]

    def receivers = [nil, "It"]

    def match(call, context)
      super unless call.arguments.size + (call.keywords.any? ? 1 : 0) > 2
    end
  end

  class OldComponent < Old::RailsExtensions::ViewComponent
    def root = %r{\A(?:.*/)?app/ui/}

    def messages = %i[label]

    def match(node, _context) = translation(".#{arguments(node).first.first}")
  end

  class NewComponent < New::RailsExtensions::ViewComponent
    def root = %r{\A(?:.*/)?app/ui/}

    def messages = %i[label]

    def match(call, _context) = translation(".#{call.arguments.first}")
  end

  # What `arguments` does not tell: flags, Symbols, `**options` and nested options
  class OldLiterals < Old::Extension
    def messages = %i[column title enum]

    def match(node, _context)
      first, = node.arguments.arguments
      last = node.arguments.arguments.last
      case node.name
      when :column
        translation("columns.#{first.unescaped}") if last.elements.first.value.is_a?(Prism::TrueNode)
      when :title
        splat = last.is_a?(Prism::KeywordHashNode) && last.elements.any?(Prism::AssocSplatNode)
        translation("titles.#{first.unescaped}") if first.is_a?(Prism::SymbolNode) && !splat
      when :enum
        last.elements.first.value.elements.map { |element| translation("statuses.#{element.key.unescaped}") }
      end
    end
  end

  class NewLiterals < New::Extension
    def messages = %i[column title enum]

    def match(call, _context)
      value = call.argument(0)&.value
      case call.name
      when :column
        translation("columns.#{value}") if call.argument(:translate)&.value == true
      when :title
        translation("titles.#{value}") if value.is_a?(Symbol) && !call.unknown_arguments?
      when :enum
        call.argument(:status).value.keys.map { |key| translation("statuses.#{key}") }
      end
    end
  end

  class OldAny < Old::Extension
    def match(node, _context) = (translation("old") if node.name == :shared)
  end

  class NewAny < New::Extension
    def match(call, _context) = (translation("new") if call.name == :shared)
  end
end

RSpec.describe "Extensions in the format of 1.3" do
  before { I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.clear }

  def keys(source, *extensions, path: "app/ui/shop/card.rb", **config)
    names = extensions.map { |name| "PrismExtensionsCompatibilitySpec::#{name}" }
    I18n::Tasks::Scanners::RubyScanner.new(config: {mode: "rails", extensions: names, **config})
      .send(:process_prism_results, path, Prism.parse(source)).map(&:first)
  end

  def quietly(&block)
    result = nil
    capture_stderr { result = block.call }
    result
  end

  let(:source) do
    <<~'RUBY'
      module Shop
        class Card
          def call
            Seo::Page.page_title("title", scope: :seo)
            Seo::Page.page_title("dynamic.#{kind}")
            Page.page_title("other_receiver")
            enum_label(Shop::Order, :state)
            enum_label(order, :state)
            enum_label(model: Shop::Order)
            it(".relative", default: "Text")
            It.it("on_it", scope: scope)
            It.it("on_it")
            it("three", 1, 2)
            it("three_with_keywords", 1, count: 2)
            column("on", translate: true)
            column("off", translate: false)
            title(:symbol)
            title("text")
            title(:with_options, **options)
            enum(status: {draft: 0, live: 1})
            label("price")
            t(".built_in")
          end
        end
      end
    RUBY
  end

  let(:expected) do
    %w[seo.title enums.shop/order shop.card.relative on_it columns.on titles.symbol statuses.draft statuses.live shop.card.price shop.card.built_in]
  end

  it "find the same keys as the ported ones" do
    old = quietly { keys(source, "OldTitle", "OldModel", "OldIt", "OldComponent", "OldLiterals") }
    expect(old).to eq(expected)
    expect(keys(source, "NewTitle", "NewModel", "NewIt", "NewComponent", "NewLiterals")).to eq(expected)
  end

  it "find the same dynamic keys as the ported ones with search.strict: false" do
    old = quietly { keys(source, "OldTitle", strict: false) }
    expect(old).to include("dynamic.\#{kind}")
    expect(keys(source, "NewTitle", strict: false)).to eq(old)
  end

  it "run next to new ones, in the order listed" do
    expect(quietly { keys("shared", "OldAny", "NewAny") }).to eq(%w[old])
    expect(quietly { keys("shared", "NewAny", "OldAny") }).to eq(%w[new])
  end

  it "warn once per class, and the new ones do not" do
    first = capture_stderr { 2.times { keys(source, "OldTitle", "OldIt", "NewTitle", "NewComponent") } }
    warnings = first.lines.grep(/DEPRECATED/)
    expect(warnings.size).to eq(2)
    expect(warnings).to match([/PrismExtensionsCompatibilitySpec::OldTitle /, /PrismExtensionsCompatibilitySpec::OldIt /])
    expect(warnings).to all(include("I18n::Tasks::Scanners::Extensions"))
  end

  it "keep the names of 1.3" do
    old = I18n::Tasks::Scanners::PrismExtensions
    expect([old::Match, old::Context, old::RailsExtensions::ALL.size, old::RailsExtensions::VIEWS_ROOT,
      old::RailsExtensions::COMPONENTS_ROOT]).to all(be_truthy)
  end

  it "rejects a call as a model" do
    context = I18n::Tasks::Scanners::Extensions::Context.new(node: nil)
    call = I18n::Tasks::Scanners::Extensions::Call.new(Prism.parse("foo").value.statements.body.first)
    expect { context.model_key(call) }.to raise_error(ArgumentError, /not the call/)
  end
end
