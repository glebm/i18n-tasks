# frozen_string_literal: true

require "prism"
require_relative "../prism_scanners/arguments"
require_relative "context"

module I18n::Tasks::Scanners
  # Extensions of the Prism scanner. See skills/i18n-tasks-prism-extension/references/prism-extensions.md.
  module PrismExtensions
    # A key used by a call that an extension's {Extension#match} found. Build it with {Extension#translation}.
    #
    # @!attribute key [String] the key. A key starting with "." is relative and resolved like the key of `t(".key")`
    #   at the same place.
    # @!attribute options [Hash{String => Object}] translation options; "scope" is applied to the key.
    # @!attribute candidate_keys [Array<String>] other keys that the call may use, e.g. `attributes.name` for
    #   `User.human_attribute_name(:name)`.
    # @!attribute raw_key [String, nil] the key as written in the source, if it differs from key. Used to highlight
    #   the key in reports.
    # @!attribute plural [Boolean, nil] whether the call passes `count:`, or nil if that is unknown. `missing` skips the
    #   missing plural forms of a key only when every call that uses it is known not to pass `count:`.
    Match = Struct.new(:key, :options, :candidate_keys, :raw_key, :default_arg, :plural, keyword_init: true)

    # Base class for extensions of the Prism scanner, listed in `search.extensions`. An extension implements {#match},
    # {#scopes}, or both:
    #
    # - {#match} (with {#messages}) finds the keys used by method calls, such as a
    #   project's own translation helpers. For translation methods that take a key like `t`, subclass
    #   {TranslationMethod} instead.
    # - {#scopes} says what a relative key, such as the one in `t(".title")`, is relative
    #   to in a file, class or method.
    #
    # One instance is made per scanner, and used for both methods.
    #
    #   # Cells (cells-rails): Decidim::HeroCell and its templates in app/cells/decidim/hero/ resolve ".title" to
    #   # "decidim.hero.title", and `cell_title(".title")` is a translation call.
    #   class CellExtension < I18n::Tasks::Scanners::PrismExtensions::Extension
    #     ROOT = %r{\A(?:.*/)?app/cells/}
    #
    #     def messages = %i[cell_title]
    #
    #     def match(node, _context)
    #       key = literal_string(arguments(node).first.first)
    #       translation(key) if key
    #     end
    #
    #     def scopes(context)
    #       return unless context.file_path&.match?(ROOT)
    #
    #       if context.template?
    #         [template_path(context.file_path, ROOT)[0...-1]]
    #       elsif context.class_name&.end_with?("Cell")
    #         [class_path(context, suffix: "_cell")]
    #       else
    #         []
    #       end
    #     end
    #   end
    class Extension
      attr_reader :scanner

      # @param scanner [I18n::Tasks::Scanners::RubyScanner, nil]
      def initialize(scanner:)
        @scanner = scanner
      end

      # @return [Boolean] whether this class implements {#match}.
      def self.implements_match?
        implements?(:match)
      end

      # @return [Boolean] whether this class implements {#scopes}.
      def self.implements_scopes?
        implements?(:scopes)
      end

      # A private helper of the same name, e.g. `match(path)` used by #scopes, does not count.
      def self.implements?(name)
        public_method_defined?(name) && instance_method(name).owner != Extension
      end
      private_class_method :implements?

      # @return [Array<Symbol>, nil] the method names {#match} looks at, or nil for every call.
      #   Read once, when the scanner is set up.
      def messages
        nil
      end

      # For each method call, the scanner asks the extensions whose {#messages} include the method name. The first one
      # whose {#match} returns a {Match} claims the call. Extensions from the config run after the built-in translation
      # calls (`t`) and before the Rails rules (`human_attribute_name`, `model_name.human`, `before_action`, `mail`),
      # so they can replace a Rails rule.
      #
      # @param node [Prism::CallNode]
      # @param context [Context] the file, class and method around the call, and model lookups. Do not keep it:
      #   the scanner reuses it for the next call.
      # @return [nil, false, Match, Array<Match>] nil or false when the extension does not handle the call.
      def match(node, context)
        nil
      end

      # For each relative key, the scanner asks the extensions from the config that implement #scopes, then, with
      # `prism: "rails"`, the built-in ones for views, ViewComponent, controllers and mailers. The first that returns
      # scopes resolves the key. A relative key that no extension resolves is not used.
      #
      # @param context [Context] where the relative key is used.
      # @return [nil, Array<Array<String>>] nil when this extension does not apply. Otherwise the scopes the key may
      #   be in, most specific first, each a list of key parts: [["users", "show"]] resolves ".title" to
      #   "users.show.title". An empty list means the key is not used.
      def scopes(context)
        nil
      end

      protected

      # @return [[Array, Hash]] the positional and keyword arguments of the call, read like those of `t` calls:
      #   literals as Ruby values (Symbols as Strings), keyword names as Strings, and values that cannot be read
      #   statically (variables, method calls, interpolations) as nil, in their place.
      #
      #   With `strict: false`, an interpolated String or Symbol is read as its source, e.g. "a.#{x}", as `t` calls
      #   are with `search.strict: false`.
      def arguments(node, strict: true)
        args, keywords = PrismScanners::Arguments.read(node, strict:)
        [args.map { |value| static_value(value) }, keywords.transform_values { |value| static_value(value) }]
      end

      # @return [Boolean] whether `search.strict` is not false. True without a scanner.
      def strict?
        scanner.nil? || scanner.config[:strict] != false
      end

      # @return [String, nil] the value of a String, Symbol or Integer literal, or nil.
      def literal_string(value)
        case value
        when String then value
        when Symbol, Integer then value.to_s
        end
      end

      # @param node [Prism::Node, nil]
      # @return [String, nil] the name of a static constant, e.g. "Foo::Bar" or "::I18n", or nil for anything else.
      def constant_name(node)
        case node
        when Prism::ConstantReadNode
          node.name.to_s
        when Prism::ConstantPathNode
          return "::#{node.name}" if node.parent.nil?

          parent = constant_name(node.parent)
          "#{parent}::#{node.name}" if parent
        end
      end

      # @param key [String, Symbol] the key; a key starting with "." is relative.
      # @param options [Hash] translation options; "scope" (or :scope) is applied to the key.
      # @param candidate_keys [String, Array<String>] other keys the call may use. Not supported for relative keys.
      # @return [Match]
      # @raise [ArgumentError] for a key that is not a String or Symbol, or candidate keys of a relative key.
      def translation(key, options: {}, candidate_keys: [])
        unless key.is_a?(String) || key.is_a?(Symbol)
          fail ArgumentError, "#{self.class.name}: the key must be a String or Symbol, got #{key.inspect}"
        end

        key = key.to_s
        candidate_keys = Array(candidate_keys).map(&:to_s)
        if key.start_with?(".") && candidate_keys.any?
          fail ArgumentError, "#{self.class.name}: candidate keys are not supported for the relative key #{key.inspect}"
        end

        Match.new(key: key, options: options.transform_keys(&:to_s), candidate_keys: candidate_keys)
      end

      # The scope of a template under a folder, as Rails derives it from the path: the folders, then the file name
      # without its extensions and without the leading underscore of a partial.
      #
      # @param file_path [String] e.g. "engines/blog/app/views/blog/posts/_form.html.erb"
      # @param root [Regexp] what to drop from the start, e.g. %r{\A(?:.*/)?app/views/}
      # @return [Array<String>] e.g. ["blog", "posts", "form"]
      def template_path(file_path, root)
        parts = file_path.sub(root, "").split("/")
        name = parts.pop.split(".").first
        parts << name.delete_prefix("_")
      end

      # @param context [Context]
      # @param suffix [String, nil] dropped from the end of the last part, e.g. "_controller".
      # @return [Array<String>] the underscored class name, e.g. ["admin", "users"] for Admin::UsersController.
      def class_path(context, suffix: nil)
        path = context.class_path
        return path if suffix.nil? || path.empty?

        [*path[0...-1], path.last.delete_suffix(suffix)]
      end

      private

      def static_value(value)
        return nil if PrismScanners::Arguments.dynamic?(value)

        value.is_a?(Array) ? value.map { |element| static_value(element) } : value
      end
    end
  end
end
