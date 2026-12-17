# frozen_string_literal: true

require "i18n/tasks/scanners/prism_matchers/key_scope"

module I18n::Tasks::Scanners::PrismMatchers
  # The key scopes that `prism: "rails"` uses after those in `search.key_scopes`. They are written with the same API
  # as your own; see {KeyScope}.
  module RailsKeyScopes
    # Everything up to and including the last `app/views/`, e.g. the folder of an engine: as in Rails, where each
    # engine adds its own `app/views` to the view paths, the key comes from the path under it.
    VIEWS_ROOT = %r{\A(?:.*/)?app/views/}
    COMPONENTS_ROOT = %r{\A(?:.*/)?app/components/}

    # Files under `app/views`: app/views/users/show.html.erb resolves ".title" to "users.show.title". Not inside a
    # class, such as a Phlex view, as Rails does not either.
    class Views < KeyScope
      def scopes(context)
        file_path = context.file_path
        return unless file_path && context.class_name.nil? && VIEWS_ROOT.match?(file_path)

        [template_path(file_path, VIEWS_ROOT)]
      end
    end

    # ViewComponent: classes under `app/components` and their templates. Blog::CardComponent and its template,
    # app/components/blog/card_component.html.erb, resolve ".title" to "blog.card_component.title". Private methods
    # are not resolved, as in controllers. For components in another folder, subclass it and override #root.
    class ViewComponent < KeyScope
      def scopes(context)
        file_path = context.file_path
        return unless file_path && root.match?(file_path)

        if context.template?
          path = template_path(file_path, root)
          # A sidecar template, app/components/blog/card_component/card_component.html.erb, uses the scope of its
          # component, blog.card_component.
          path.delete_at(-2) if path.size > 1 && path[-2] == path[-1]
          [path]
        elsif context.class_name.nil? || context.private_method?
          []
        else
          [context.class_path]
        end
      end

      # @return [Regexp] what to drop from the start of a file path.
      def root
        COMPONENTS_ROOT
      end
    end

    # Controllers: Admin::UsersController#create resolves ".notice" to "admin.users.create.notice", or, as Rails
    # does, to "admin.users.notice". Private methods are not actions and are not resolved; the actions that call them
    # or use them in a `before_action` are.
    class Controller < KeyScope
      def scopes(context)
        return unless context.class_name&.end_with?("Controller")
        return [] if context.private_method?

        path = class_path(context, suffix: "_controller")
        method_name = context.method_name
        method_name ? [[*path, method_name], path] : [path]
      end
    end

    # Mailers: UserMailer#welcome resolves ".subject" to "user_mailer.welcome.subject".
    class Mailer < KeyScope
      def scopes(context)
        return unless context.class_name&.end_with?("Mailer")
        return [] if context.private_method?

        [[*context.class_path, *context.method_name]]
      end
    end

    ALL = [Views, ViewComponent, Controller, Mailer].freeze
  end
end
