# frozen_string_literal: true

# Reads the arguments of a Prism::CallNode into plain Ruby values, for turning calls into translations and
# occurrences. Used in the PrismScanners::Visitor class.
module I18n::Tasks::Scanners::PrismScanners
  module Arguments
    # The value of an argument that cannot be read statically, e.g. a variable, a method call or an interpolated
    # string. It keeps its position in the arguments, so `t(key, "x")` does not read "x" as the key.
    DYNAMIC = Object.new
    def DYNAMIC.inspect = "DYNAMIC"
    DYNAMIC.freeze

    module_function

    # @return [Array(Array, Hash)] the positional arguments and the keyword arguments, with String keys
    # @param locals [Hash{Symbol => Object}] static values of local variables, see LocalLiterals
    def read(call_node, locals: {})
      arguments = call_node.arguments&.arguments || []
      keywords, positional = arguments.partition { |argument| argument.is_a?(Prism::KeywordHashNode) }

      [positional.map { |argument| value(argument, locals:) }, keywords.first ? keywords(keywords.first, locals:) : {}]
    end

    def dynamic?(value)
      DYNAMIC.equal?(value)
    end

    def value(node, locals: {}) # rubocop:disable Metrics/CyclomaticComplexity
      case node
      when Prism::StringNode then node.content
      when Prism::SymbolNode then node.value
      when Prism::IntegerNode then node.value
      when Prism::ArrayNode then node.elements.map { |element| value(element, locals:) }
      # Shorthand hash syntax, e.g. `scope:` for `scope: scope`.
      when Prism::ImplicitNode then value(node.value, locals:)
      # A local variable assigned a literal once in the method, e.g. `scope = %i[events]`.
      when Prism::LocalVariableReadNode then locals.fetch(node.name, DYNAMIC)
      # Adjacent string literals, e.g. `"a.b" \ ".c"`, are static. Any other interpolation is not.
      when Prism::InterpolatedStringNode
        node.parts.all?(Prism::StringNode) ? node.parts.map(&:content).join : DYNAMIC
      else DYNAMIC
      end
    end

    def keywords(node, locals: {})
      node.elements.each_with_object({}) do |element, hash|
        next if element.is_a?(Prism::AssocSplatNode)

        hash[value(element.key)] = value(element.value, locals:)
      end
    end
  end
end
