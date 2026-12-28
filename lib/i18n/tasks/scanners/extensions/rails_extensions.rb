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

    # The key parts of a class: by its file's name, and by its own. Rails uses its own name, with the acronyms in the
    # app's inflections, which the file's name tells: `OAuthController` in oauth_controller.rb is "oauth". But if only
    # the autoloader knows the acronym (`autoloader.inflector.inflect`), it is "o_auth" for Rails.
    module ClassPaths
      private

      # @return [Array<Array<String>>] one path, or two if they differ
      def class_paths(context, suffix: nil)
        [context.class_path, context.class_name.underscore.split("/")].uniq.map do |path|
          suffix ? [*path[0...-1], path.last.delete_suffix(suffix)] : path
        end
      end
    end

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
      include ClassPaths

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
          class_paths(context)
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
      include ClassPaths

      def scopes(context)
        return unless context.class_name&.end_with?("Controller")
        return [] if context.private_method?

        method_name = context.method_name
        class_paths(context, suffix: "_controller").flat_map { |path| method_name ? [[*path, method_name], path] : [path] }
      end
    end

    # Mailers: UserMailer#welcome resolves ".subject" to "user_mailer.welcome.subject". Classes with another name, such
    # as Notifier, are mailers if their superclass is named like one, or if they are in `app/mailers`.
    class Mailer < Extension
      include ClassPaths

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

        class_paths(context).map { |path| [*path, *context.method_name] }
      end
    end

    ALL = [Views, ViewComponent, Controller, Mailer].freeze
  end
end
