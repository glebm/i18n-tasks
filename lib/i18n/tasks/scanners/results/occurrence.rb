# frozen_string_literal: true

module I18n::Tasks
  module Scanners
    module Results
      # The occurrence of some key in a file.
      #
      # @note This is a value type. Equality and hash code are determined from the attributes.
      class Occurrence
        # @return [String] source path relative to the current working directory.
        attr_reader :path

        # @return [Integer] count of characters in the file before the occurrence.
        attr_reader :pos

        # @return [Integer] line number of the occurrence, counting from 1.
        attr_reader :line_num

        # @return [Integer] position of the start of the occurrence in the line, counting from 1.
        attr_reader :line_pos

        # @return [String] the line of the occurrence, excluding the last LF or CRLF.
        attr_reader :line

        # @return [String, nil] the value of the `default:` argument of the translate call.
        attr_reader :default_arg

        # @return [String, nil] the raw key (for relative keys and references)
        attr_accessor :raw_key

        # @return [Array<String>, nil] candidate keys that may be used at runtime
        attr_reader :candidate_keys

        # @return [Array<Array<String>>, nil] the lookup chains that make up `candidate_keys`, if there are several: the
        #   call may be on one of several classes, e.g. `errors.add` in a parent model, and each class uses the first key
        #   of its own chain that has a value. nil if `candidate_keys` is the only chain.
        attr_reader :candidate_chains

        # @return [Boolean, nil] whether this key was used with a `count:` argument (plural usage).
        #   `true`  - explicitly used as plural (Prism scanner detected `count:`)
        #   `false` - explicitly used without `count:` (Prism scanner, no count)
        #   `nil`   - unknown (e.g., from a non-Prism scanner that doesn't track this)
        attr_reader :plural

        # @return [Boolean] whether this is not a use of the key, but a call that may look it up with `count:`, e.g. a
        #   `default: :key` fallback or `helpers.t("key", count: n)`. `missing` reads these to check the plural forms of
        #   the key. They are not in the used keys.
        attr_reader :hint

        # @param path        [String]
        # @param pos         [Integer]
        # @param line_num    [Integer]
        # @param line_pos    [Integer]
        # @param line        [String]
        # @param raw_key     [String, nil]
        # @param default_arg [String, nil]
        # @param candidate_keys   [Array<String>, nil]
        # @param candidate_chains [Array<Array<String>>, nil]
        # @param plural      [Boolean, nil]
        # @param hint        [Boolean]
        # rubocop:disable Metrics/ParameterLists
        def initialize(path:, pos:, line_num:, line_pos:, line:, raw_key: nil, default_arg: nil, candidate_keys: nil,
          candidate_chains: nil, plural: nil, hint: false)
          @path = path
          @pos = pos
          @line_num = line_num
          @line_pos = line_pos
          @line = line
          @raw_key = raw_key
          @default_arg = default_arg
          @candidate_keys = candidate_keys
          @candidate_chains = candidate_chains
          @plural = plural
          @hint = hint
        end
        # rubocop:enable Metrics/ParameterLists

        def inspect
          "Occurrence(#{@path}:#{@line_num}, line_pos: #{@line_pos}, pos: #{@pos}, raw_key: #{@raw_key}, candidate_keys: #{@candidate_keys}, default_arg: #{@default_arg}, plural: #{@plural}, hint: #{@hint}, line: #{@line})" # rubocop:disable Layout/LineLength
        end

        def ==(other)
          other.path == @path && other.pos == @pos && other.line_num == @line_num && other.line == @line &&
            other.raw_key == @raw_key && other.default_arg == @default_arg && other.candidate_keys == @candidate_keys &&
            other.candidate_chains == @candidate_chains && other.plural == @plural && other.hint == @hint
        end

        def eql?(other)
          self == other
        end

        def hash
          [@path, @pos, @line_num, @line_pos, @line, @default_arg, @candidate_keys, @candidate_chains, @plural, @hint].hash
        end

        # @param raw_key [String]
        # @param range [Parser::Source::Range]
        # @param default_arg [String, nil]
        # @return [Results::Occurrence]
        def self.from_range(raw_key:, range:, default_arg: nil)
          Occurrence.new(
            path: range.source_buffer.name,
            pos: range.begin_pos,
            line_num: range.line,
            line_pos: range.column,
            line: range.source_line,
            raw_key: raw_key,
            default_arg: default_arg
          )
        end
      end
    end
  end
end
