# frozen_string_literal: true

require "i18n/tasks/scanners/prism_matchers/context"

module I18n::Tasks::Scanners
  module PrismMatchers
    # Base class for key scopes: they say what a relative key, such as the one in `t(".title")`, is relative to.
    # List yours in `search.key_scopes`.
    #
    # For each relative key, the scanner asks the key scopes from the config, then, with `prism: "rails"`, the
    # built-in ones for views, ViewComponent, controllers and mailers. The first that returns scopes resolves the
    # key. A relative key that no key scope resolves is not used.
    #
    #   # Cells (cells-rails): Decidim::HeroCell and its templates in app/cells/decidim/hero/ resolve ".title" to
    #   # "decidim.hero.title".
    #   class CellKeyScope < I18n::Tasks::Scanners::PrismMatchers::KeyScope
    #     ROOT = %r{\A(?:.*/)?app/cells/}
    #
    #     def scopes(context)
    #       return unless context.file_path&.match?(ROOT)
    #
    #       if context.template?
    #         # The folder of the template, without the template's name.
    #         [template_path(context.file_path, ROOT)[0...-1]]
    #       elsif context.class_name&.end_with?("Cell")
    #         [class_path(context, suffix: "_cell")]
    #       else
    #         []
    #       end
    #     end
    #   end
    class KeyScope
      attr_reader :scanner

      # @param scanner [I18n::Tasks::Scanners::RubyScanner, nil]
      def initialize(scanner:)
        @scanner = scanner
      end

      # @param context [Context] where the relative key is used.
      # @return [nil, Array<Array<String>>] nil when this key scope does not apply. Otherwise the scopes the key may
      #   be in, most specific first, each a list of key parts: [["users", "show"]] resolves ".title" to
      #   "users.show.title". An empty list means the key is not used.
      def scopes(context)
        fail NotImplementedError, "#{self.class.name}#scopes"
      end

      protected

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
