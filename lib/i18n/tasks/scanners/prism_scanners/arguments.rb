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

    # @param dynamic [Boolean] read the parts of keys that cannot be read statically as `#{...}` placeholders,
    #   e.g. `t("items.#{type}")` as `items.#{type}`. Calls that may pass `count:` also get placeholders for
    #   any other value, e.g. `t(key, count: n)` as `#{key}`, so that they are reported as dynamic keys.
    # @return [Array(Array, Hash, Boolean|nil)] the positional arguments, the keyword arguments with String keys,
    #   and whether the call passes `count:`, or nil if that is unknown.
    def read(call_node, dynamic: false)
      arguments = call_node.arguments&.arguments || []
      positional, options_node = split_options(arguments)
      plural = plural?(positional, options_node)
      placeholders = if !dynamic then false
      elsif plural == false then :interpolated
      else :all
      end

      [
        positional.map { |argument| value(argument, placeholders) },
        options_node ? keywords(options_node, placeholders) : {},
        plural
      ]
    end

    def dynamic?(value)
      DYNAMIC.equal?(value)
    end

    # @param placeholders [false, :interpolated, :all] which values that cannot be read become `#{...}` placeholders
    def value(node, placeholders = false) # rubocop:disable Metrics/CyclomaticComplexity
      case node
      when Prism::StringNode then node.content
      when Prism::SymbolNode then node.value
      when Prism::IntegerNode then node.value
      when Prism::ArrayNode then node.elements.map { |element| value(element, placeholders) }
      # Shorthand hash syntax, e.g. `scope:` for `scope: scope`.
      when Prism::ImplicitNode
        (placeholders == :all) ? placeholder(node.value.name) : value(node.value, placeholders)
      # Adjacent string literals, e.g. `"a.b" \ ".c"`, are static. Any other interpolation is not.
      when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode
        (placeholders || !dynamic_parts?(node)) ? interpolated_parts(node) : DYNAMIC
      else
        (placeholders == :all) ? placeholder(node.slice) : DYNAMIC
      end
    end

    def keywords(node, placeholders = false)
      node.elements.each_with_object({}) do |element, hash|
        next if element.is_a?(Prism::AssocSplatNode)

        hash[value(element.key)] = value(element.value, placeholders)
      end
    end

    # Options may also be passed as an explicit hash, e.g. `t("key", {count: 1})`.
    def split_options(arguments)
      options_node = arguments.last if arguments.last.is_a?(Prism::KeywordHashNode) || arguments.last.is_a?(Prism::HashNode)
      [options_node ? arguments[...-1] : arguments, options_node]
    end

    # Unknown when the options may contain anything (e.g. `count`): a splat, a computed key, or options passed as a
    # variable, e.g. `t(:key, opts)`.
    def plural?(positional, options_node)
      return nil if positional.length > 1 || positional.any?(Prism::SplatNode)
      return false unless options_node

      keys = options_node.elements.map { |element| element.is_a?(Prism::AssocSplatNode) ? DYNAMIC : value(element.key) }
      keys.include?("count") unless keys.any? { |key| !key.is_a?(String) }
    end

    def placeholder(source)
      "\#{#{source}}"
    end

    def interpolated_parts(node)
      node.parts.map do |part|
        case part
        when Prism::StringNode then part.content
        # Adjacent literals such as `"items." "#{type}"` nest an interpolated string in another.
        when Prism::InterpolatedStringNode then interpolated_parts(part)
        # `"#@kind"` interpolates a variable without braces.
        when Prism::EmbeddedVariableNode then placeholder(part.variable.slice)
        else part.slice
        end
      end.join
    end

    def dynamic_parts?(node)
      node.parts.any? do |part|
        part.is_a?(Prism::InterpolatedStringNode) ? dynamic_parts?(part) : !part.is_a?(Prism::StringNode)
      end
    end
  end
end
