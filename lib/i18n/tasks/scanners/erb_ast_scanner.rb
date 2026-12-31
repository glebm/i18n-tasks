# frozen_string_literal: true

require "i18n/tasks/scanners/ruby_scanner"
require "i18n/tasks/scanners/occurrence_from_position"
require "prism"

module I18n::Tasks::Scanners
  # Scan for I18n.translate calls in ERB-file using regexp and Prism
  class ErbAstScanner < RubyScanner
    include OccurrenceFromPosition

    DEFAULT_REGEXP = /<%(={1,2}|-|\#-?|%)?(.*?)([-=])?%>/m

    private

    # Called in RubyScanner
    def prism_parse_file(path)
      occurrences = []
      content = read_file(path)

      content.scan(DEFAULT_REGEXP) do |indicator, code, _tailch, _rspace|
        match = Regexp.last_match
        character = indicator ? indicator[0] : nil
        start = match.begin(0) + 2 + (character&.size || 0)

        case character
        when "=", nil, "-"
          occurrences += process_code(path, code, content, start)
        when "#", "#-"
          occurrences += process_comments(path, code, content, start)
        end
      end

      occurrences
    end

    def process_code(path, code, content, start)
      return [] if code.strip.empty? # skip empty ERB tags

      process_prism_results(path, Prism.parse(code, **PRISM_PARSE_OPTIONS), first_line: first_line(content, start)).map do |key, occurrence|
        [
          key,
          occurrence_from_position(
            path,
            content,
            start + occurrence.pos,
            raw_key: occurrence.raw_key,
            default_arg: occurrence.default_arg,
            candidate_keys: occurrence.candidate_keys,
            plural: occurrence.plural,
            hint: occurrence.hint
          )
        ]
      end
    end

    def process_comments(path, code, content, start)
      return [] if code.strip.empty?

      # ERB comments are not executed, so only the `i18n-tasks-use` magic comments
      # inside them are relevant. Turn every line into a Ruby comment so that
      # commented-out code (e.g. `<%# t("key") %>`) is not reported as used.
      parsed = Prism.parse(code.each_line.map { |line| "##{line.sub(/\A[ \t#]*/, "")}" }.join, **PRISM_PARSE_OPTIONS)
      process_prism_results(path, parsed, first_line: first_line(content, start)).map do |key, occurrence|
        [
          key,
          occurrence_from_position(
            path,
            content,
            start + (code.index(key) || occurrence.pos),
            raw_key: occurrence.raw_key,
            default_arg: occurrence.default_arg,
            candidate_keys: occurrence.candidate_keys,
            plural: occurrence.plural,
            hint: occurrence.hint
          )
        ]
      end
    end

    def first_line(content, start)
      -> { content[0...start].count("\n") + 1 }
    end
  end
end
