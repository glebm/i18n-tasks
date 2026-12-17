# frozen_string_literal: true

require "prism/visitor"
require "set"

module I18n::Tasks::Scanners::PrismScanners
  # Collects Ruby class inheritance from Prism ASTs so Rails model translation
  # lookups (`human_attribute_name` and `model_name.human`) can follow
  # single-table inheritance chains.
  class ModelHierarchy
    BASE_CLASS_KEYS = %w[
      active_record/base
      application_record
      object
      basic_object
      struct
      data
    ].to_set.freeze

    def self.extract_constant(node)
      case node
      when Prism::ConstantReadNode
        [[node.name.to_s.underscore], false]
      when Prism::ConstantPathNode
        parts = []
        current = node
        anchored = false
        while current
          case current
          when Prism::ConstantPathNode
            parts.unshift(current.name.to_s.underscore)
            if current.parent.nil?
              anchored = true
              break
            end
            current = current.parent
          when Prism::ConstantReadNode
            parts.unshift(current.name.to_s.underscore)
            break
          else
            return nil
          end
        end
        [parts, anchored]
      end
    end

    def self.qualify_constant(parts, scopes:, anchored: false)
      relative_key = parts.join("/")
      (anchored || scopes.empty?) ? relative_key : "#{scopes.last}/#{relative_key}"
    end

    def initialize
      @defined_classes = Set.new
      @superclasses = {}
      @abstract_classes = Set.new
      @includes = {}
    end

    def add_ast(node)
      node.accept(Collector.new(self))
      self
    end

    def register(class_key, superclass_key: nil, scopes: [], anchored: false)
      @defined_classes << class_key
      @superclasses[class_key] ||= [superclass_key, scopes, anchored] if superclass_key
    end

    def mark_abstract(class_key)
      @abstract_classes << class_key
    end

    # @param module_name [String] as written, e.g. "AttrJson::Model".
    def add_include(class_key, module_name)
      (@includes[class_key] ||= []) << module_name
    end

    # @return [Array<String>] the modules that the class and its superclasses defined in the scanned files include,
    #   as written, the class's own first.
    def includes_for(model_key)
      keys = [model_key]
      visited = Set.new(keys)
      current = model_key
      while (entry = @superclasses[current])
        superclass_key, scopes, anchored = entry
        current = resolve_constant(superclass_key, scopes: scopes, anchored: anchored)
        break unless visited.add?(current)

        keys << current
      end
      keys.flat_map { |key| @includes[key] || [] }
    end

    def resolve_constant(constant_key, scopes: [], anchored: false)
      return constant_key if anchored || scopes.empty?

      scopes.reverse_each do |scope|
        candidate = "#{scope}/#{constant_key}"
        return candidate if @defined_classes.include?(candidate)
      end

      constant_key
    end

    # Returns ancestor model i18n keys (excluding `model_key` itself) in Rails
    # lookup order, stopping before abstract or framework base classes.
    def ancestors_for(model_key)
      ancestors = []
      visited = Set.new([model_key])
      current = model_key

      loop do
        entry = @superclasses[current]
        break unless entry

        superclass_key, scopes, anchored = entry
        resolved = resolve_constant(superclass_key, scopes: scopes, anchored: anchored)
        break if resolved.nil? || BASE_CLASS_KEYS.include?(resolved) || @abstract_classes.include?(resolved)
        break unless visited.add?(resolved)

        ancestors << resolved
        current = resolved
      end

      ancestors
    end

    class Collector < Prism::Visitor
      def initialize(hierarchy)
        @hierarchy = hierarchy
        @scopes = []
        @current_class_key = nil
        super()
      end

      def visit_module_node(node)
        extracted = ModelHierarchy.extract_constant(node.constant_path)
        return super unless extracted

        @scopes.push(ModelHierarchy.qualify_constant(extracted[0], scopes: @scopes, anchored: extracted[1]))
        begin
          super
        ensure
          @scopes.pop
        end
      end

      def visit_class_node(node)
        extracted = ModelHierarchy.extract_constant(node.constant_path)
        return super unless extracted

        class_key = ModelHierarchy.qualify_constant(extracted[0], scopes: @scopes, anchored: extracted[1])
        superclass = ModelHierarchy.extract_constant(node.superclass)
        superclass_key, superclass_anchored = superclass ? [superclass[0].join("/"), superclass[1]] : [nil, false]
        @hierarchy.register(
          class_key,
          superclass_key: superclass_key,
          scopes: @scopes.dup,
          anchored: superclass_anchored
        )

        previous_class_key = @current_class_key
        @scopes.push(class_key)
        @current_class_key = class_key
        begin
          super
        ensure
          @scopes.pop
          @current_class_key = previous_class_key
        end
      end

      def visit_def_node(_node)
      end

      def visit_call_node(node)
        if @current_class_key && abstract_class_declaration?(node)
          @hierarchy.mark_abstract(@current_class_key)
          return
        end
        if @current_class_key && node.name == :include && node.receiver.nil?
          node.arguments&.arguments&.each do |argument|
            name = constant_name(argument)
            @hierarchy.add_include(@current_class_key, name) if name
          end
          return
        end

        visit(node.block) if node.block
      end

      private

      def constant_name(node)
        return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        node.full_name.delete_prefix("::")
      rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
        nil
      end

      def abstract_class_declaration?(node)
        case node.name
        when :primary_abstract_class, :abstract_class!
          node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
        when :abstract_class=
          node.receiver.is_a?(Prism::SelfNode) &&
            node.arguments&.arguments&.size == 1 &&
            node.arguments.arguments.first.is_a?(Prism::TrueNode)
        else
          false
        end
      end
    end
  end
end
