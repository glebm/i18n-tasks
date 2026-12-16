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
    def read(call_node)
      arguments = call_node.arguments&.arguments || []
      keywords, positional = arguments.partition { |argument| argument.is_a?(Prism::KeywordHashNode) }

      [positional.map { |argument| value(argument) }, keywords.first ? keywords(keywords.first) : {}]
    end

    # The text of a literal `default:` keyword argument, which `add-missing` writes as the value.
    # A Symbol or an Array is a list of keys to look up, not text, so it is not read.
    # @return [String, Hash{String => String, nil}, nil] a String, a Hash (e.g. of plural forms) whose values are the
    #   String literals, or nil for a value that is not one, or nil
    def default_text(call_node)
      keywords = call_node.arguments&.arguments&.find { |argument| argument.is_a?(Prism::KeywordHashNode) }
      default = keywords&.elements&.find do |element|
        element.is_a?(Prism::AssocNode) && key_name(element.key) == "default"
      end&.value
      return literal_text(default) unless default.is_a?(Prism::HashNode)

      default.elements.each_with_object({}) do |element, hash|
        next unless element.is_a?(Prism::AssocNode)

        name = key_name(element.key)
        text = literal_text(element.value)
        hash[name] = text if name
      end.presence
    end

    # @return [String, nil] the name of a Symbol or String hash key
    def key_name(node)
      case node
      when Prism::SymbolNode, Prism::StringNode then node.unescaped
      end
    end

    # @return [String, nil] the content of a String literal, including adjacent literals, or nil
    def literal_text(node)
      case node
      when Prism::StringNode then node.unescaped
      when Prism::InterpolatedStringNode then node.parts.map(&:unescaped).join if node.parts.all?(Prism::StringNode)
      end
    end

    def dynamic?(value)
      DYNAMIC.equal?(value)
    end

    def value(node) # rubocop:disable Metrics/CyclomaticComplexity
      case node
      when Prism::StringNode then node.content
      when Prism::SymbolNode then node.value
      when Prism::IntegerNode then node.value
      when Prism::ArrayNode then node.elements.map { |element| value(element) }
      # Shorthand hash syntax, e.g. `scope:` for `scope: scope`.
      when Prism::ImplicitNode then value(node.value)
      # Adjacent string literals, e.g. `"a.b" \ ".c"`, are static. Any other interpolation is not.
      when Prism::InterpolatedStringNode
        node.parts.all?(Prism::StringNode) ? node.parts.map(&:content).join : DYNAMIC
      else DYNAMIC
      end
    end

    def keywords(node)
      node.elements.each_with_object({}) do |element, hash|
        next if element.is_a?(Prism::AssocSplatNode)

        hash[value(element.key)] = value(element.value)
      end
    end
  end
end
