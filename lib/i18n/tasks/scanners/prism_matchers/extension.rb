# frozen_string_literal: true

require "prism"
require "i18n/tasks/scanners/prism_matchers/context"

module I18n::Tasks::Scanners
  # Matchers and key scopes of the Prism scanner.
  module PrismMatchers
    # A key used by a call found by a matcher.
    #
    # @!attribute key [String] the key. A key starting with "." is relative and resolved like the key of `t(".key")`
    #   at the same place.
    # @!attribute options [Hash{String => Object}] translation options; "scope" is applied to the key.
    # @!attribute candidate_keys [Array<String>] other keys that the call may use, e.g. `attributes.name` for
    #   `User.human_attribute_name(:name)`.
    # @!attribute raw_key [String, nil] the key as written in the source, if it differs from key. Used to highlight
    #   the key in reports.
    Match = Struct.new(:key, :options, :candidate_keys, :raw_key, :default_arg, keyword_init: true)

    # Base class for the Prism scanner's matchers and key scopes:
    #
    # - A matcher implements {#match} (and usually {#messages}): it finds the keys used by method calls, such as
    #   {TranslateMatcher}.
    # - A key scope implements {#scopes}: it says what a relative key, such as the one in `t(".title")`, is relative
    #   to in a file, class or method, such as those in {RailsKeyScopes}.
    class Extension
      attr_reader :scanner

      # @param scanner [I18n::Tasks::Scanners::RubyScanner, nil]
      def initialize(scanner:)
        @scanner = scanner
      end

      # @return [Array<Symbol>, nil] the method names {#match} looks at, or nil for every call.
      #   Read once, when the scanner is set up.
      def messages
        nil
      end

      # For each method call, the scanner asks the matchers whose {#messages} include the method name. The first one
      # whose {#match} returns a {Match} claims the call. The Rails rules (`human_attribute_name`, `model_name.human`,
      # `before_action`, `mail`) handle the calls that no matcher claims.
      #
      # @param node [Prism::CallNode]
      # @param context [nil] reserved for where the call is.
      # @return [nil, false, Match, Array<Match>] nil or false when the matcher does not handle the call.
      def match(node, context)
        nil
      end

      # For each relative key, the scanner asks its key scopes: with `prism: "rails"`, the built-in ones for views,
      # ViewComponent, controllers and mailers. The first that returns scopes resolves the key. A relative key that no key scope resolves is not used.
      #
      # @param context [Context] where the relative key is used.
      # @return [nil, Array<Array<String>>] nil when this key scope does not apply. Otherwise the scopes the key may
      #   be in, most specific first, each a list of key parts: [["users", "show"]] resolves ".title" to
      #   "users.show.title". An empty list means the key is not used.
      def scopes(context)
        nil
      end

      protected

      # @return [Boolean] whether `search.strict` is not false. True without a scanner.
      def strict?
        scanner.nil? || scanner.config[:strict] != false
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
    end
  end
end
