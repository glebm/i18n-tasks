# frozen_string_literal: true

require "i18n/tasks/date_time_formats"
require "i18n/tasks/scanners/pattern_scanner"

module I18n::Tasks::Scanners
  # Scans for I18n.t(key, scope: ...) usages
  # both scope: "literal", and scope: [:array, :of, 'literals'] forms are supported
  # Caveat: scope is only detected when it is the first argument
  #
  # Also finds the formats of dates and times, as in `l(date, format: :short)`.
  class PatternWithScopeScanner < PatternScanner
    FORMAT_ARG_RE = /(?:\bformat:|:format\s*=>)\s*(?<format>:(?:\w+|"[^"\n]+"|'[^'\n]+'))/
    # The arguments before the format may have calls with their own arguments, as in `l(at(1, 2), format: :short)`, but
    # the format is not one of a call around this one or inside it, as in `link_to(l(date), path(format: :csv))`.
    LOCALIZE_RE = /
      (?<=^|[^\p{L}_'\-.]|[^\p{L}'-]I18n\.|I18n\.) (?:l(?:ocalize)?|time_tag) [( ]
      (?:[^()\n]|(?<parens>\((?>[^()\n]+|\g<parens>)*\)))+? ,\s* #{FORMAT_ARG_RE}
    /x

    protected

    def scan_file(path)
      super + scan_formats(path)
    end

    # @return [Array<[key, Results::Occurrence]>]
    def scan_formats(path)
      text = read_file(path)
      # Most files, such as large JavaScript files, have no such argument
      return [] unless text.include?("format") && text.match?(FORMAT_ARG_RE)

      text.to_enum(:scan, LOCALIZE_RE).filter_map do
        match = Regexp.last_match
        format = strip_literal(match[:format])
        keys = I18n::Tasks::DateTimeFormats.keys(format)
        location = occurrence_from_position(path, text, match.begin(0), raw_key: format, candidate_keys: keys,
          candidate_chains: keys.map { |key| [key] }, plural: false)
        [keys.first, location] if valid_key?(keys.first) && !exclude_line?(location.line, path)
      end
    end

    def default_pattern
      # capture the first argument and scope argument if present
      # The scope is read in a lookahead, so that the match ends after the first argument and a translate call inside
      # the scope, as in `t("a", scope: t("b"))`, is still found.
      /#{super}
      (?: (?= \s*,\s* #{scope_arg_re} ) | ) (?# capture scope in second argument )
      /x
    end

    # Given
    # @param [MatchData] match
    # @param [String] path
    # @return [String] full absolute key name with scope resolved if any
    def match_to_key(match, path, location)
      key = super
      scope = match[1]
      if scope
        scope_parts = extract_literal_or_array_of_literals(scope)
        return nil if scope_parts.nil? || scope_parts.empty?

        "#{scope_parts.join(".")}.#{key}"
      else
        key unless match[0] =~ /\A\w/
      end
    end

    # parse expressions with literals and variable
    def first_argument_re
      /(?: (?: #{literal_re} ) | #{expr_re} )/x
    end

    # strip literals, convert expressions to #{interpolations}
    def strip_literal(val)
      if val =~ /\A[\w@]/
        "\#{#{val}}"
      else
        super
      end
    end

    # scope: literal or code expression or an array of these
    def scope_arg_re
      /(?:
         :scope\s*=>\s* | (?# :scope => :home )
         scope:\s*        (?#    scope: :home )
        ) (\[[^\n)%#]*\]|[^\n)%#,}]*)/x
    end

    # match a limited subset of code expressions (no parenthesis, commas, etc)
    def expr_re
      /[\w@.&|\s?!]+/
    end

    # extract literal or array of literals
    # returns nil on any other input
    # rubocop:disable Metrics/MethodLength,Metrics/PerceivedComplexity
    def extract_literal_or_array_of_literals(s)
      literals = []
      braces_stack = []
      acc = []
      consume_literal = proc do
        acc_str = acc.join
        if acc_str =~ literal_re
          literals << strip_literal(acc_str)
          acc = []
        else
          return nil
        end
      end
      s.each_char.with_index do |c, i|
        if c == "["
          return nil unless braces_stack.empty?

          braces_stack.push(i)
        elsif c == "]"
          break
        elsif c == ","
          consume_literal.call
          break if braces_stack.empty?
        elsif c =~ VALID_KEY_CHARS || /['":]/ =~ c
          acc << c
        elsif c !~ /\s/
          return nil
        end
      end
      consume_literal.call unless acc.empty?
      literals
    end
    # rubocop:enable Metrics/MethodLength,Metrics/PerceivedComplexity
  end
end
