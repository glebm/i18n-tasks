# frozen_string_literal: true

require_relative "extension"

module I18n::Tasks::Scanners::Extensions
  # The extensions that `mode: "rails"` uses to resolve relative keys, after those in `search.extensions`. They
  # are written with the same API as your own; see {Extension#scopes}.
  module RailsExtensions
    # Everything up to and including the last `app/views/`, e.g. the folder of an engine: as in Rails, where each
    # engine adds its own `app/views` to the view paths, the key comes from the path under it.
    VIEWS_ROOT = %r{\A(?:.*/)?app/views/}
    COMPONENTS_ROOT = %r{\A(?:.*/)?app/components/}

    # Files under `app/views`: app/views/users/show.html.erb resolves ".title" to "users.show.title". Not inside a
    # class, such as a Phlex view, as Rails does not either.
    class Views < Extension
      def scopes(context)
        file_path = context.file_path
        return unless file_path && context.class_name.nil? && VIEWS_ROOT.match?(file_path)

        [template_path(file_path, VIEWS_ROOT)]
      end
    end

    # ViewComponent: classes under `app/components` and their templates. Blog::CardComponent and its template,
    # app/components/blog/card_component.html.erb, resolve ".title" to "blog.card_component.title", in any method,
    # as ViewComponent does. For components in another folder, subclass it and override #root.
    class ViewComponent < Extension
      def scopes(context)
        file_path = context.file_path
        return unless file_path && root.match?(file_path)

        if context.template?
          path = template_path(file_path, root)
          # A sidecar template, app/components/blog/card_component/card_component.html.erb, uses the scope of its
          # component, blog.card_component.
          path.delete_at(-2) if path.size > 1 && path[-2] == path[-1]
          [path]
        elsif context.class_name.nil?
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
    class Controller < Extension
      def scopes(context)
        return unless context.class_name&.end_with?("Controller")
        return [] if context.private_method?

        path = class_path(context, suffix: "_controller")
        method_name = context.method_name
        method_name ? [[*path, method_name], path] : [path]
      end
    end

    # Mailers: UserMailer#welcome resolves ".subject" to "user_mailer.welcome.subject". Classes with another name, such
    # as Notifier, are mailers if their superclass is named like one, or if they are in `app/mailers`.
    class Mailer < Extension
      SUPERCLASS = /Mailer\z|\A(?:::)?ActionMailer::Base\z/
      MAILERS_ROOT = %r{(?:\A|/)app/mailers/}

      # @param class_name [String, nil]
      # @param superclass_name [String, nil] as written
      # @param file_path [String, nil]
      def self.mailer?(class_name:, superclass_name:, file_path:)
        return false if class_name.nil?

        class_name.end_with?("Mailer") || SUPERCLASS.match?(superclass_name) || MAILERS_ROOT.match?(file_path)
      end

      def scopes(context)
        return unless self.class.mailer?(
          class_name: context.class_name, superclass_name: context.superclass_name, file_path: context.file_path
        )
        return [] if context.private_method?

        [[*context.class_path, *context.method_name]]
      end
    end

    ALL = [Views, ViewComponent, Controller, Mailer].freeze
  end
end
