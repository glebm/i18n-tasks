# frozen_string_literal: true

require "set"
require "yaml"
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

          # @return [String]
          def dump(tree, options)
            options ||= {}
            yaml = emit_with_astral_chars(tree, options)
            stripped = strip_trailing_spaces(yaml)
            return stripped if round_trips?(stripped, tree)
            # Stripping can change a folded value whose wrapped line ends in a space: keep the spaces then,
            # rather than give up on writing astral characters as they are.
            return yaml if stripped != yaml && round_trips?(yaml, tree)

            tree.to_yaml(options)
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

          # Psych escapes astral characters (most emoji) as `\UXXXXXXXX`, and a value containing one
          # can never be written as a literal block. To avoid both, swap each distinct astral character
          # for a Private Use Area character that libyaml considers printable and that does not occur
          # in the tree, then swap them back in the emitted text. One character stands in for one,
          # so line wrapping is unchanged.
          def emit_with_astral_chars(tree, options)
            visitor = Psych::Visitors::YAMLTree.create(options)
            visitor << tree
            ast = visitor.tree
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
        end
      end
    end
  end
end
