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

    # Returns ancestor model i18n keys (excluding `model_key` itself) in Rails
    # lookup order, stopping before abstract or framework base classes.
    # For an Active Model class, only the superclasses that are Active Model classes themselves, as Rails looks up only
    # the ancestors that respond to `model_name`.
    def ancestors_for(model_key)
      chain = superclass_chain(model_key)
      unless active_record?(model_key, chain)
        last_active_model = [model_key, *chain].rindex { |key| active_model_class?(key) }
        chain = chain.first(last_active_model) if last_active_model
      end
      chain.take_while do |key|
        !BASE_CLASS_KEYS.include?(key) && !@abstract_classes.include?(key)
      end
    end

    # @return ["activerecord", "activemodel"] the scope of the model's translations, as Rails's `i18n_scope`:
    #   `activemodel` for a class that includes ActiveModel::Model, ActiveModel::API or ActiveModel::Validations, or
    #   extends ActiveModel::Translation, itself or in a superclass, and is not an Active Record model; `activerecord`
    #   otherwise, also for a class not defined in the scanned files.
    def i18n_scope(model_key)
      chain = superclass_chain(model_key)
      return "activerecord" if active_record?(model_key, chain)

      ([model_key, *chain].any? { |key| active_model_class?(key) }) ? "activemodel" : "activerecord"
    end

    # A class that inherits from ActiveRecord::Base, ApplicationRecord or an abstract class: an Active Record model, as
    # including an Active Model module there changes nothing.
    private def active_record?(model_key, chain)
      [model_key, *chain].any? { |key| ACTIVE_RECORD_BASE_KEYS.include?(key) || @abstract_classes.include?(key) }
    end

    # @return [Boolean] whether the class itself includes or extends an Active Model module that gives it
    #   `i18n_scope`.
    private def active_model_class?(key)
      @includes[key]&.any? { |name| ACTIVE_MODEL_INCLUDES.include?(name) } ||
        @extends[key]&.any? { |name| ACTIVE_MODEL_EXTENDS.include?(name) } || false
    end

    # @return [Array<String>] the superclasses of the class defined in the scanned files, nearest first, without
    #   the class itself, up to a class not defined in them or a cycle.
    private def superclass_chain(model_key)
      chain = []
      visited = Set.new([model_key])
      current = model_key
      while (entry = @superclasses[current])
        superclass_key, scopes, anchored = entry
        current = resolve_constant(superclass_key, scopes: scopes, anchored: anchored)
        break unless visited.add?(current)

        chain << current
      end
      chain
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

            if node.name == :include
              @hierarchy.add_include(@current_class_key, name)
            else
              @hierarchy.add_extend(@current_class_key, name)
            end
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
