# frozen_string_literal: true

require "prism/visitor"
require_relative "arguments"

module I18n::Tasks::Scanners::PrismScanners
  # The local variables of a method that are assigned a literal exactly once, e.g.
  # `scope = %i[events show]` in `def show; scope = %i[events show]; t(:title, scope:); end`.
  # A variable that is also a parameter, a block parameter, or written in any other way is left out,
  # since its value at a call cannot be known statically.
  class LocalLiterals < Prism::Visitor
    # @param def_node [Prism::DefNode]
    # @return [Hash{Symbol => Object}] variable names and their static values
    def self.for(def_node)
      collector = new
      def_node.parameters&.accept(collector)
      def_node.body&.accept(collector)
      collector.literals
    end

    def initialize
      @writes = Hash.new(0)
      @values = {}
      super
    end

    def literals
      @values.select { |name, value| @writes[name] == 1 && !Arguments.dynamic?(value) }
    end

    def visit_local_variable_write_node(node)
      record(node.name, Arguments.value(node.value))
      super
    end

    # Every other way to write a local variable: `+=`, `||=`, `&&=`, multiple assignment, `rescue => e`, etc.
    %i[
      local_variable_operator_write_node local_variable_or_write_node local_variable_and_write_node
      local_variable_target_node
      required_parameter_node optional_parameter_node rest_parameter_node required_keyword_parameter_node
      optional_keyword_parameter_node keyword_rest_parameter_node block_parameter_node block_local_variable_node
    ].each do |type|
      define_method(:"visit_#{type}") do |node|
        record(node.name, Arguments::DYNAMIC) if node.name
        super(node)
      end
    end

    # Nested scopes have their own local variables.
    def visit_def_node(_node)
    end

    def visit_class_node(_node)
    end

    def visit_module_node(_node)
    end

    def visit_singleton_class_node(_node)
    end

    private

    def record(name, value)
      @writes[name] += 1
      @values[name] = value
    end
  end
end
