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

    # Whether the call passes `count:`. Options may also be passed as an explicit hash, e.g. `t("key", {count: 1})`.
    # @param positional [Integer] the number of positional arguments before the options, e.g. 1 for the key of `t`.
    # @return [Boolean, nil] nil when the options may contain anything (e.g. `count`): a splat, a computed key, or
    #   options passed as a variable, e.g. `t(:key, opts)`.
    def plural(call_node, positional: 1)
      arguments = call_node.arguments&.arguments || []
      options_node = options_node(call_node)
      rest = options_node ? arguments[...-1] : arguments
      return nil if rest.length > positional || rest.any?(Prism::SplatNode)
      return false unless options_node

      keys = options_node.elements.map { |element| element.is_a?(Prism::AssocNode) ? value(element.key) : DYNAMIC }
      keys.include?("count") unless keys.any? { |key| !key.is_a?(String) }
    end

    # The keys of a `default:` keyword argument: Symbols, alone or in an Array, are keys that I18n looks up with the
    # same options, e.g. `count:`, if the key is missing. Strings are text, and are left out.
    # @return [Array<String>]
    def default_keys(call_node)
      default = options_node(call_node)&.elements&.find do |element|
        element.is_a?(Prism::AssocNode) && key_name(element.key) == "default"
      end&.value
      nodes = default.is_a?(Prism::ArrayNode) ? default.elements : [default]
      # `:"#{kind}_sizes"` is read as a dynamic key, `\#{kind}_sizes`
      nodes.filter_map do |node|
        case node
        when Prism::SymbolNode then node.unescaped
        when Prism::InterpolatedSymbolNode then interpolated(node, strict: false)
        end
      end
    end

    # @return [Prism::KeywordHashNode, Prism::HashNode, nil] the options: keyword arguments, or a Hash literal passed
    #   as the last argument, e.g. `t("key", {count: 1})`
    def options_node(call_node)
      last = call_node.arguments&.arguments&.last
      last if last.is_a?(Prism::KeywordHashNode) || last.is_a?(Prism::HashNode)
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

    # @return [Object, nil] a value from {.read} for extensions, with nil for what cannot be read statically
    def static(value)
      return nil if dynamic?(value)

      value.is_a?(Array) ? value.map { |element| static(element) } : value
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
        # `"#@kind"` interpolates a variable without braces.
        when Prism::EmbeddedVariableNode then source(part.variable)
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

      source(node)
    end

    # @return [String] the source of a value that cannot be read statically, as an interpolation, e.g. `\#{key}`.
    def source(node)
      "\#{#{node.slice}}"
    end
  end
end
