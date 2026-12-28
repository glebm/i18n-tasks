# frozen_string_literal: true

require_relative "call"

module I18n::Tasks::Scanners
  module Extensions
    # Where in the code a call is: the file, the class and the method around it.
    #
    # Extensions get one as the second argument of {Extension#match} and as the argument of {Extension#scopes}.
    # The scanner reuses the object that #match gets for the next calls, so read what you need in
    # #match and do not keep the object.
    class Context
      # @param node [PrismScanners::Root] the place in the scanner's tree: the file, a module, a class, a method or
      #   a `before_action`.
      # @param visitor [PrismScanners::Visitor, nil] gives the model lookups; nil when the keys are resolved.
      def initialize(node:, visitor: nil)
        @node = node
        @visitor = visitor
      end

      # @api private
      attr_writer :node, :visitor

      # @return [String, nil] the path of the file as the scanner reads it, e.g. "app/views/users/show.html.erb".
      #   nil for `i18n-tasks-use` comments that are read on their own.
      def file_path
        @node.file_path
      end

      # @return [Boolean] whether the file is a template (ERB and the like), not a Ruby file.
      def template?
        path = file_path
        !path.nil? && !path.end_with?(".rb")
      end

      # @return [Boolean] whether the scanner runs with `mode: "rails"`.
      def rails?
        @node.rails
      end

      # @return [String, nil] the name of the innermost class around the call, with the modules and classes it is
      #   nested in, e.g. "Decidim::ContentBlocks::HeroCell". nil outside a class.
      def class_name
        class_node&.constant_name
      end

      # @return [Array<String>] {#class_name} underscored, e.g. ["decidim", "content_blocks", "hero_cell"].
      #   Empty outside a class. As the acronyms of the app's inflections are unknown here, a file named after the
      #   class says how: `OAuthController` in oauth_controller.rb is ["oauth_controller"].
      def class_path
        parts = class_node&.constant_path_parts || []
        file_parts = file_path.to_s.delete_suffix(".rb").split("/").last(parts.size)
        (file_parts.join("/").delete("_") == parts.join("/").delete("_")) ? file_parts : parts
      end

      # @return [String, nil] the superclass of the innermost class as written, e.g. "ApplicationController".
      def superclass_name
        class_node&.superclass_name
      end

      # @return [String, nil] the name of the method the call is in, e.g. "show". nil outside a method, and in the
      #   block of a `before_action`.
      def method_name
        method_node&.name&.to_s
      end

      # @return [Boolean] whether that method is private or protected.
      def private_method?
        method = method_node
        !method.nil? && method.private?
      end

      # The model a constant names, resolved like the scanner resolves `User.human_attribute_name`: within the
      # modules around the call. Only available in #match.
      #
      # @param expression [Expression, nil] e.g. the receiver of the call.
      # @return [String, nil] the model's key, e.g. "admin/user" for `Admin::User`; the current class's for nil,
      #   `self` and `self.class`; nil for anything else.
      # @raise [ArgumentError] for a {Call}, which is not a model.
      def model_key(expression)
        fail ArgumentError, "model_key takes a receiver or an argument of the call, not the call" if expression.is_a?(Call)

        # Extensions in the format of 1.3 pass a Prism::Node.
        @visitor&.model_key(expression.is_a?(Expression) ? expression.prism_node : expression)
      end

      # @param model_key [String] e.g. "admin/user"
      # @return [Array<String>] the keys of the model's superclasses defined in the scanned files, nearest first,
      #   stopping before abstract classes and base classes such as ApplicationRecord. For an Active Model class, only
      #   the superclasses that are Active Model classes too, as Rails looks keys up under those only.
      def model_ancestors(model_key)
        @visitor&.model_ancestors(model_key) || []
      end

      # @param model_key [String] e.g. "admin/user"
      # @return [Array<String>] the modules the model and its superclasses `include`, as written, e.g.
      #   ["AttrJson::Model"]. Only modules included in the class body, from the scanned files.
      def model_includes(model_key)
        @visitor&.model_includes(model_key) || []
      end

      private

      def class_node
        node = @node
        node = node.parent until node.nil? || node.is_a?(PrismScanners::ParsedClass)
        node
      end

      def method_node
        node = @node
        node = node.parent until node.nil? || method_or_class?(node)
        node if node.is_a?(PrismScanners::ParsedMethod)
      end

      def method_or_class?(node)
        node.is_a?(PrismScanners::ParsedMethod) || node.is_a?(PrismScanners::ParsedClass)
      end
    end
  end
end
