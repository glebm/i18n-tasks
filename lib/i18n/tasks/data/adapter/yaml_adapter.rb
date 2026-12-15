# frozen_string_literal: true

require "set"
require "yaml"
require "i18n/tasks/command_error"

module I18n::Tasks
  module Data
    module Adapter
      module YamlAdapter
        # Matches a `\UXXXXXXXX` escape, but not one whose backslash is itself escaped (`\\U...`).
        # Lowercase `\u` is accepted too, as patches that pre-escape emoji (e.g. to keep literal blocks) emit it.
        EMOJI_REGEX = /(?<!\\)((?:\\\\)*)\\[uU](\h{8})/
        TRAILING_SPACE_REGEX = / $/
        # libyaml treats every character outside the Basic Multilingual Plane as non-printable:
        # https://github.com/yaml/libyaml/issues/279
        ASTRAL_CHAR_REGEX = /[\u{10000}-\u{10FFFF}]/
        PRIVATE_USE_CHARS = ("\u{E000}".."\u{F8FF}")

        SCALAR_STYLES = %w[auto double_quoted preserve].freeze

        # Private option: the current text of the file being written, used by `scalar_style: preserve`.
        # `dump` removes it before the options reach Psych.
        EXISTING_CONTENT_OPTION = :__i18n_tasks_existing_content

        class << self
          # @return [Hash] locale tree
          def parse(str, options)
            if YAML.method(:load).arity.abs == 2
              YAML.safe_load(str, **(options || {}), permitted_classes: [Symbol], aliases: true)
            else
              # older jruby and rbx 2.2.7 do not accept options
              YAML.load(str)
            end
          end

          # @param options [Hash, nil] Psych emitter options, plus `scalar_style` (auto, double_quoted or preserve).
          # @return [String]
          def dump(tree, options)
            options = (options || {}).dup
            resolver = style_resolver(extract_scalar_style(options), options.delete(EXISTING_CONTENT_OPTION))
            candidates(tree, options, resolver).find { |yaml| round_trips?(yaml, tree) } || tree.to_yaml(options)
          end

          # @raise [CommandError] if `scalar_style` is not one of SCALAR_STYLES.
          def validate_write_options!(options)
            scalar_style(options) if options.respond_to?(:key?)
          end

          # @return [Boolean] whether the given write options ask for `scalar_style: preserve`.
          def preserve_style?(options)
            return false unless options.respond_to?(:key?)

            scalar_style_value(options).to_s == "preserve"
          end

          # Turns `\UXXXXXXXX` escapes back into the characters they encode.
          # No longer used by `dump`; kept for code that patches the adapter.
          # @return [String]
          def restore_emojis(yaml)
            yaml.gsub(EMOJI_REGEX) do
              cp = Regexp.last_match(2).to_i(16)
              valid_codepoint?(cp) ? "#{Regexp.last_match(1)}#{[cp].pack("U")}" : Regexp.last_match(0)
            end
          end

          # @return [String]
          def strip_trailing_spaces(yaml)
            yaml.gsub(TRAILING_SPACE_REGEX, "")
          end

          private

          # The texts `dump` tries in order, built only as needed: the requested styles with trailing spaces stripped,
          # then with them kept (stripping can change a folded value whose wrapped line ends in a space), then the
          # same two with Psych's own styles if a requested style cannot hold a value exactly.
          def candidates(tree, options, resolver)
            Enumerator.new do |out|
              [resolver, nil].uniq.each do |styles|
                yaml = emit(tree, options, styles)
                stripped = strip_trailing_spaces(yaml)
                out << stripped
                out << yaml if stripped != yaml
              end
            end
          end

          # Builds the Psych AST, applies the scalar styles from `resolver` (if any), then emits it with astral
          # characters masked.
          def emit(tree, options, resolver)
            visitor = Psych::Visitors::YAMLTree.create(options)
            visitor << tree
            ast = visitor.tree
            if resolver
              ast.children.each { |document| restyle(document.children.first, tree, [], resolver) }
            end
            emit_with_astral_chars(ast, options)
          end

          # Psych escapes astral characters (most emoji) as `\UXXXXXXXX`, and a value containing one
          # can never be written as a literal block. To avoid both, swap each distinct astral character
          # for a Private Use Area character that libyaml considers printable and that does not occur
          # in the tree, then swap them back in the emitted text. One character stands in for one,
          # so line wrapping is unchanged.
          def emit_with_astral_chars(ast, options)
            scalars = ast.each.grep(Psych::Nodes::Scalar)
            # A string in another encoding cannot hold astral characters as UTF-8, and scanning it with a UTF-8
            # regexp would raise. Leave such strings to Psych.
            scalars = scalars.select { |node| utf8?(node.value) }
            astral = scalars.flat_map { |node| node.value.scan(ASTRAL_CHAR_REGEX) }.uniq
            return ast.yaml(nil, options) if astral.empty?

            used = scalars.each_with_object(Set.new) { |node, set| node.value.each_char { |c| set << c } }
            placeholders = PRIVATE_USE_CHARS.lazy.reject { |c| used.include?(c) }.first(astral.size)
            return ast.yaml(nil, options) if placeholders.size < astral.size

            mask = astral.zip(placeholders).to_h
            scalars.each { |node| node.value = node.value.gsub(ASTRAL_CHAR_REGEX, mask) }
            ast.yaml(nil, options).gsub(/[#{placeholders.join}]/, mask.invert)
          end

          # Reads `yaml` back with every class the tree holds permitted (the tree was read with them allowed),
          # and checks that it gives the tree again.
          def round_trips?(yaml, tree)
            loaded =
              if YAML.method(:load).arity.abs == 2
                YAML.safe_load(yaml, permitted_classes: value_classes(tree), aliases: true)
              else
                parse(yaml, {})
              end
            loaded == tree
          rescue Psych::Exception
            false
          end

          def value_classes(tree)
            collect_classes(tree, Set[Symbol]).to_a
          end

          def collect_classes(node, classes)
            case node
            when Hash then node.each { |k, v| collect_classes(v, collect_classes(k, classes)) }
            when Array then node.each { |v| collect_classes(v, classes) }
            else classes << node.class
            end
            classes
          end

          def utf8?(str)
            str.encoding == Encoding::UTF_8 && str.valid_encoding?
          end

          def valid_codepoint?(cp)
            cp <= 0x10FFFF && !(0xD800..0xDFFF).cover?(cp)
          end

          # Walks the Ruby object and the Psych AST side by side, so that only nodes emitted for a String value
          # are restyled. Symbols, numbers, booleans, nil and keys are left as Psych emits them.
          def restyle(node, obj, path, resolver)
            case node
            when Psych::Nodes::Mapping
              return unless obj.is_a?(Hash) && node.children.size == obj.size * 2

              node.children.each_slice(2).zip(obj.each_pair) do |(_key_node, value_node), (key, value)|
                restyle(value_node, value, path + [key.to_s], resolver)
              end
            when Psych::Nodes::Sequence
              return unless obj.is_a?(Array) && node.children.size == obj.size

              node.children.zip(obj).each_with_index do |(child, value), index|
                restyle(child, value, path + [index], resolver)
              end
            when Psych::Nodes::Scalar
              # A tag means Psych emitted something other than a plain String (e.g. !binary or a subclass).
              return unless obj.instance_of?(String) && node.tag.nil?

              style = resolver.call(path, obj)
              node.style = style if style
            end
          end

          # @return [Proc, nil] (path, string) -> Psych scalar style, or nil to keep Psych's choice.
          #   nil for `auto`.
          def style_resolver(style, existing_content)
            case style
            when "double_quoted"
              lambda do |_path, value|
                value.include?("\n") ? Psych::Nodes::Scalar::LITERAL : Psych::Nodes::Scalar::DOUBLE_QUOTED
              end
            when "preserve"
              styles = existing_styles(existing_content)
              ->(path, value) { preserved_style(styles[path], value) }
            end
          end

          # Plain values are left to Psych: a changed value such as "yes" or "a: b" may need quotes now.
          # A quoted value that now has a line break is written as a literal block, as quoted multi-line
          # scalars are hard to read. Folded (>) values are kept folded; `dump` falls back if one cannot be
          # emitted exactly.
          def preserved_style(style, value)
            case style
            when Psych::Nodes::Scalar::SINGLE_QUOTED, Psych::Nodes::Scalar::DOUBLE_QUOTED
              value.include?("\n") ? Psych::Nodes::Scalar::LITERAL : style
            when Psych::Nodes::Scalar::LITERAL, Psych::Nodes::Scalar::FOLDED
              style
            end
          end

          # @return [Hash{Array => Integer}] key path (an array, so that keys with dots do not collide) => style
          def existing_styles(content)
            styles = {}
            return styles if content.nil? || content.empty?

            Psych.parse_stream(content).children.each do |document|
              collect_styles(document.children.first, [], styles)
            end
            styles
          rescue Psych::Exception
            {}
          end

          def collect_styles(node, path, styles)
            case node
            when Psych::Nodes::Mapping
              node.children.each_slice(2) do |key_node, value_node|
                next unless key_node.is_a?(Psych::Nodes::Scalar)

                collect_styles(value_node, path + [key_node.value], styles)
              end
            when Psych::Nodes::Sequence
              node.children.each_with_index { |child, index| collect_styles(child, path + [index], styles) }
            when Psych::Nodes::Scalar
              styles[path] = node.style
            end
          end

          def extract_scalar_style(options)
            style = scalar_style(options)
            options.delete(:scalar_style)
            options.delete("scalar_style")
            style
          end

          def scalar_style(options)
            value = scalar_style_value(options)
            style = value.nil? ? "auto" : value.to_s
            unless SCALAR_STYLES.include?(style)
              fail CommandError, "Invalid data.yaml.write.scalar_style: #{value.inspect}. " \
                                 "Expected one of: #{SCALAR_STYLES.join(", ")}"
            end
            style
          end

          def scalar_style_value(options)
            options.key?(:scalar_style) ? options[:scalar_style] : options["scalar_style"]
          end
        end
      end
    end
  end
end
