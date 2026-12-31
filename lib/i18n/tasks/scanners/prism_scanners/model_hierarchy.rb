# frozen_string_literal: true

require "prism/visitor"
require "set"

module I18n::Tasks::Scanners::PrismScanners
  # Collects Ruby class inheritance from Prism ASTs so Rails model translation
  # lookups (`human_attribute_name` and `model_name.human`) can follow
  # single-table inheritance chains, and use the `activemodel` scope for Active Model classes.
  class ModelHierarchy
    # Classes whose subclasses are Active Record models, so their translations are under `activerecord`.
    ACTIVE_RECORD_BASE_KEYS = %w[active_record/base application_record].to_set.freeze

    # Modules whose `include` gives a class the `activemodel` translation scope: each extends ActiveModel::Translation.
    ACTIVE_MODEL_INCLUDES = %w[ActiveModel::Model ActiveModel::API ActiveModel::Validations].to_set.freeze

    # Modules whose `extend` gives a class the `activemodel` translation scope.
    ACTIVE_MODEL_EXTENDS = %w[ActiveModel::Translation].to_set.freeze

    BASE_CLASS_KEYS = %w[
      active_record/base
      application_record
      object
      basic_object
      struct
      data
    ].to_set.freeze

    # The methods that {Collector} calls. {ModelHierarchyBuilder} records these calls.
    COLLECTED = %i[register mark_abstract add_include add_extend].freeze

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
      @extends = {}
    end

    def add_ast(node)
      node.accept(Collector.new(self))
      self
    end

    def register(class_key, superclass_key: nil, scopes: [], anchored: false)
      @subclasses = nil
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

    # @param module_name [String] as written, e.g. "ActiveModel::Translation".
    def add_extend(class_key, module_name)
      (@extends[class_key] ||= []) << module_name
    end

    # @return [Array<String>] the modules that the class and its superclasses defined in the scanned files include,
    #   as written, the class's own first.
    def includes_for(model_key)
      [model_key, *superclass_chain(model_key)].flat_map { |key| @includes[key] || [] }
    end

    def resolve_constant(constant_key, scopes: [], anchored: false)
      return constant_key if anchored || scopes.empty?

      scopes.reverse_each do |scope|
        candidate = "#{scope}/#{constant_key}"
        return candidate if @defined_classes.include?(candidate)
      end

      constant_key
    end

    # Whether `class_key` inherits from ApplicationRecord or ActiveRecord::Base.
    # A class whose chain leaves the scanned code before reaching either is not.
    def active_record?(class_key)
      superclass_chain(class_key).any? { |key| ACTIVE_RECORD_BASE_KEYS.include?(key) }
    end

    # Whether the class has no records of its own, so that Rails never looks up translations under its key.
    def abstract?(class_key)
      ACTIVE_RECORD_BASE_KEYS.include?(class_key) || @abstract_classes.include?(class_key)
    end

    # @return [Array<String>] the direct and indirect subclasses of the class defined in the scanned files, sorted.
    def descendants_for(class_key)
      @subclasses ||= @superclasses.keys.group_by { |key| superclass_of(key) }
      found = Set.new
      queue = [class_key]
      while (current = queue.shift)
        @subclasses[current]&.each { |key| queue << key if key != class_key && found.add?(key) }
      end
      found.sort
    end

    # Returns ancestor model i18n keys (excluding `model_key` itself) in Rails
    # lookup order, stopping before abstract or framework base classes.
    # For an Active Model class, only the superclasses that are Active Model classes themselves, as Rails looks up only
    # the ancestors that respond to `model_name`.
    def ancestors_for(model_key)
      chain = superclass_chain(model_key)
      chain = chain.first([model_key, *chain].rindex { |key| active_model_class?(key) }) if active_model?(model_key)
      chain.take_while do |key|
        !BASE_CLASS_KEYS.include?(key) && !@abstract_classes.include?(key)
      end
    end

    # @return ["activerecord", "activemodel"] the scope of the model's translations, as Rails's `i18n_scope`.
    def i18n_scope(model_key)
      active_model?(model_key) ? "activemodel" : "activerecord"
    end

    # A class that includes or extends an Active Model module, itself or in a superclass, and does not inherit from
    # ActiveRecord::Base, ApplicationRecord or an abstract class: in an Active Record model, the module changes nothing.
    # A class not defined in the scanned files is taken for an Active Record model.
    private def active_model?(model_key)
      classes = [model_key, *superclass_chain(model_key)]
      classes.none? { |key| ACTIVE_RECORD_BASE_KEYS.include?(key) || @abstract_classes.include?(key) } &&
        classes.any? { |key| active_model_class?(key) }
    end

    # Whether the class itself includes or extends an Active Model module that gives it `i18n_scope`.
    private def active_model_class?(key)
      @includes[key]&.any? { |name| ACTIVE_MODEL_INCLUDES.include?(name) } ||
        @extends[key]&.any? { |name| ACTIVE_MODEL_EXTENDS.include?(name) }
    end

    # @return [Array<String>] the superclasses of the class defined in the scanned files, nearest first, without
    #   the class itself, up to a class not defined in them or a cycle.
    private def superclass_chain(model_key)
      chain = []
      visited = Set.new([model_key])
      current = model_key
      while (current = superclass_of(current))
        break unless visited.add?(current)

        chain << current
      end
      chain
    end

    private def superclass_of(class_key)
      superclass_key, scopes, anchored = @superclasses[class_key]
      resolve_constant(superclass_key, scopes: scopes, anchored: anchored) if superclass_key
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
        if @current_class_key && (node.name == :include || node.name == :extend) && node.receiver.nil?
          node.arguments&.arguments&.each do |argument|
            name = constant_name(argument)
            next unless name

            (node.name == :include) ? @hierarchy.add_include(@current_class_key, name) : @hierarchy.add_extend(@current_class_key, name)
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
