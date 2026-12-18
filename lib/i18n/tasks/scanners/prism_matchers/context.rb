# frozen_string_literal: true

module I18n::Tasks::Scanners
  module PrismMatchers
    # Where in the code a call is: the file, the class and the method around it.
    #
    # Matchers get one as the second argument of {Extension#match}, and key scopes as the argument of
    # {Extension#scopes}. The scanner reuses the object a matcher gets for the next calls, so read what you need in
    # #match and do not keep the object.
    class Context
      # @param node [PrismScanners::Root] the place in the scanner's tree: the file, a module, a class, a method or
      #   a `before_action`.
      def initialize(node:)
        @node = node
      end

      # @api private
      attr_writer :node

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

      # @return [Boolean] whether the scanner runs with `prism: "rails"`.
      def rails?
        @node.rails
      end

      # @return [String, nil] the name of the innermost class around the call, with the modules and classes it is
      #   nested in, e.g. "Decidim::ContentBlocks::HeroCell". nil outside a class.
      def class_name
        class_node&.constant_name
      end

      # @return [Array<String>] {#class_name} underscored, e.g. ["decidim", "content_blocks", "hero_cell"].
      #   Empty outside a class.
      def class_path
        class_node&.constant_path_parts || []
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
