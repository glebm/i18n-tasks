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

    # @param strict [Boolean] if false, interpolated strings and symbols are read with the source of their dynamic
    #   parts kept, e.g. `"a.#{x}"`, and an element of an array that cannot be read statically is read as its
    #   source, e.g. `\#{action_name}`, as the legacy scanner does with `search.strict: false`.
    # @return [Array(Array, Hash)] the positional arguments and the keyword arguments, with String keys
    def read(call_node, strict: true)
      arguments = call_node.arguments&.arguments || []
      keywords, positional = arguments.partition { |argument| argument.is_a?(Prism::KeywordHashNode) }

      [
        positional.map { |argument| value(argument, strict:) },
        keywords.first ? keywords(keywords.first, strict:) : {}
      ]
    end

    def dynamic?(value)
      DYNAMIC.equal?(value)
    end

    def value(node, strict: true) # rubocop:disable Metrics/CyclomaticComplexity
      case node
      when Prism::StringNode then node.content
      when Prism::SymbolNode then node.value
      when Prism::IntegerNode then node.value
      when Prism::ArrayNode then node.elements.map { |element| array_element(element, strict:) }
      # Shorthand hash syntax, e.g. `scope:` for `scope: scope`.
      when Prism::ImplicitNode then value(node.value, strict:)
      when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode then interpolated(node, strict:)
      else DYNAMIC
      end
    end

    def keywords(node, strict: true)
      node.elements.each_with_object({}) do |element, hash|
        next if element.is_a?(Prism::AssocSplatNode)

        hash[value(element.key)] = value(element.value, strict:)
      end
    end

    # Adjacent string literals, e.g. `"a.b" \ ".c"`, are static. Any other interpolation is only read
    # in non-strict mode, keeping the source of its dynamic parts, e.g. `status.#{status}`.
    def interpolated(node, strict:)
      return node.parts.map(&:content).join if node.parts.all?(Prism::StringNode)
      return DYNAMIC if strict

      node.parts.map do |part|
        case part
        when Prism::StringNode then part.content
        # Adjacent string literals with interpolation, e.g. `"a." "#{b}"`
        when Prism::InterpolatedStringNode then interpolated(part, strict:)
        else part.slice
        end
      end.join
    end

    # In non-strict mode, an element that cannot be read statically, e.g. `action_name` in
    # `scope: ["devise.mailer", action_name]`, is read as its source: `\#{action_name}`.
    def array_element(node, strict:)
      element = value(node, strict:)
      return element if strict || !dynamic?(element)
      return element if node.is_a?(Prism::NilNode) || node.is_a?(Prism::TrueNode) || node.is_a?(Prism::FalseNode)

      "\#{#{node.slice}}"
    end
  end
end
