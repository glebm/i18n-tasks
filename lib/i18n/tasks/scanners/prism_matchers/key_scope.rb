# frozen_string_literal: true

require "i18n/tasks/scanners/prism_matchers/extension"

module I18n::Tasks::Scanners
  module PrismMatchers
    # Base class for key scopes: they say what a relative key, such as the one in `t(".title")`, is relative to.
    # List yours in `search.extensions`. See {Extension}.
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
    class KeyScope < Extension
      # @param context [Context] where the relative key is used.
      # @return [nil, Array<Array<String>>] see {Extension#scopes}.
      def scopes(context)
        fail NotImplementedError, "#{self.class.name}#scopes"
      end
    end
  end
end
