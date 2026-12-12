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
            yaml = strip_trailing_spaces(emit_with_astral_chars(tree, options || {}))
            round_trips?(yaml, tree) ? yaml : tree.to_yaml(options || {})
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
            astral = scalars.flat_map { |node| node.value.scan(ASTRAL_CHAR_REGEX) }.uniq
            return ast.yaml(nil, options) if astral.empty?

            used = scalars.each_with_object(Set.new) { |node, set| node.value.each_char { |c| set << c } }
            placeholders = PRIVATE_USE_CHARS.lazy.reject { |c| used.include?(c) }.first(astral.size)
            return ast.yaml(nil, options) if placeholders.size < astral.size

            mask = astral.zip(placeholders).to_h
            scalars.each { |node| node.value = node.value.gsub(ASTRAL_CHAR_REGEX, mask) }
            ast.yaml(nil, options).gsub(/[#{placeholders.join}]/, mask.invert)
          end

          def round_trips?(yaml, tree)
            parse(yaml, {}) == tree
          rescue Psych::Exception
            false
          end

          def valid_codepoint?(cp)
            cp <= 0x10FFFF && !(0xD800..0xDFFF).cover?(cp)
          end
        end
      end
    end
  end
end
