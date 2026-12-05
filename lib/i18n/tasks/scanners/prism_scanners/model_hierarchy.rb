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

    def initialize
      @defined_classes = Set.new
      @superclasses = {}
      @abstract_classes = Set.new
    end

    def add_ast(node)
      node.accept(Collector.new(self))
      self
    end

    def register(class_key, superclass_key: nil, namespace: [], anchored: false)
      @defined_classes << class_key
      @superclasses[class_key] ||= [superclass_key, namespace, anchored] if superclass_key
    end

    def mark_abstract(class_key)
      @abstract_classes << class_key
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

        resolved = resolve_superclass(*entry)
        break if resolved.nil? || BASE_CLASS_KEYS.include?(resolved) || @abstract_classes.include?(resolved)
        break unless visited.add?(resolved)

        ancestors << resolved
        current = resolved
      end

      ancestors
    end

    private

    def resolve_superclass(superclass_key, namespace, anchored)
      return nil if BASE_CLASS_KEYS.include?(superclass_key)
      return superclass_key if anchored || namespace.empty?

      namespace.length.downto(1) do |depth|
        candidate = [*namespace.first(depth), superclass_key].join("/")
        return candidate if @defined_classes.include?(candidate)
      end

      superclass_key
    end

    class Collector < Prism::Visitor
      def initialize(hierarchy)
        @hierarchy = hierarchy
        @namespace = []
        @current_class_key = nil
        super()
      end

      def visit_module_node(node)
        extracted = extract_constant(node.constant_path)
        return super unless extracted

        parts, anchored = extracted
        previous_namespace = @namespace
        @namespace = anchored ? parts : @namespace + parts
        super
      ensure
        @namespace = previous_namespace if extracted
      end

      def visit_class_node(node)
        extracted = extract_constant(node.constant_path)
        return super unless extracted

        parts, anchored = extracted
        enclosing_namespace = @namespace
        class_parts = anchored ? parts : enclosing_namespace + parts
        class_key = class_parts.join("/")

        superclass = extract_constant(node.superclass)
        superclass_key, superclass_anchored = superclass ? [superclass[0].join("/"), superclass[1]] : [nil, false]
        @hierarchy.register(
          class_key,
          superclass_key: superclass_key,
          namespace: enclosing_namespace.dup,
          anchored: superclass_anchored
        )

        previous_namespace = @namespace
        previous_class_key = @current_class_key
        @namespace = class_parts
        @current_class_key = class_key
        super
      ensure
        if extracted
          @namespace = previous_namespace
          @current_class_key = previous_class_key
        end
      end

      def visit_call_node(node)
        if @current_class_key && abstract_class_declaration?(node)
          @hierarchy.mark_abstract(@current_class_key)
        end
        super
      end

      private

      def abstract_class_declaration?(node)
        case node.name
        when :primary_abstract_class, :abstract_class!
          node.receiver.nil?
        when :abstract_class=
          node.receiver.is_a?(Prism::SelfNode) &&
            node.arguments&.arguments&.size == 1 &&
            node.arguments.arguments.first.is_a?(Prism::TrueNode)
        else
          false
        end
      end

      def extract_constant(node)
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
    end
  end
end
