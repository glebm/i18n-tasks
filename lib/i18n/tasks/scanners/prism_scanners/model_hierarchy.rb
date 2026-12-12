# frozen_string_literal: true

require "prism/visitor"
require "set"

module I18n::Tasks::Scanners::PrismScanners
  # Collects Ruby class inheritance from Prism ASTs so Rails model translation
  # lookups (`human_attribute_name` and `model_name.human`) can follow
  # single-table inheritance chains, and which classes are plain ActiveModel
  # classes that Rails translates under `activemodel.*` instead of `activerecord.*`.
  class ModelHierarchy
    BASE_CLASS_KEYS = %w[
      active_record/base
      application_record
      object
      basic_object
      struct
      data
    ].to_set.freeze

    # Modules that set a class's i18n scope to `activemodel`, with how they are mixed in.
    # ActiveModel::Model and ActiveModel::API extend ActiveModel::Translation.
    ACTIVE_MODEL_MIXINS = {
      include: %w[active_model/model active_model/api].to_set.freeze,
      extend: %w[active_model/translation].to_set.freeze
    }.freeze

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
      @active_model_classes = Set.new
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

    def mark_active_model(class_key)
      @active_model_classes << class_key
    end

    # The Rails i18n scope for a model: `activemodel` when the class or any
    # superclass mixes in ActiveModel's translation, otherwise `activerecord`.
    def i18n_scope_for(model_key)
      visited = Set.new
      current = model_key

      while current && visited.add?(current)
        return "activemodel" if @active_model_classes.include?(current)

        superclass_key, scopes, anchored = @superclasses[current]
        break unless superclass_key

        current = resolve_constant(superclass_key, scopes: scopes, anchored: anchored)
      end

      "activerecord"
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
        if @current_class_key && active_model_mixin?(node)
          @hierarchy.mark_active_model(@current_class_key)
          return
        end

        visit(node.block) if node.block
      end

      private

      def active_model_mixin?(node)
        modules = ACTIVE_MODEL_MIXINS[node.name]
        return false unless modules
        return false unless node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

        node.arguments&.arguments&.any? do |argument|
          extracted = ModelHierarchy.extract_constant(argument)
          extracted && modules.include?(extracted[0].join("/"))
        end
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
