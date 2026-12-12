# frozen_string_literal: true

require "i18n/tasks/scanners/ruby_scanner"
require "i18n/tasks/scanners/local_ruby_parser"
require "i18n/tasks/scanners/occurrence_from_position"
require "prism"

module I18n::Tasks::Scanners
  # Scan for I18n.translate calls in ERB-file using regexp and Parser/Prism
  class ErbAstScanner < RubyScanner
    include OccurrenceFromPosition

    DEFAULT_REGEXP = /<%(={1,2}|-|\#-?|%)?(.*?)([-=])?%>/m

    # Parser scanner, method called in RubyScanner
    def ast_parser_parse_file(path)
      @ruby_parser ||= LocalRubyParser.new(ignore_blocks: true)
      super
    end

    private

    # Parse file on path and returns AST and comments.
    #
    # @param path Path to file to parse
    # @return [{Parser::AST::Node}, [Parser::Source::Comment]]
    def path_to_ast_and_comments(path)
      comments = []
      buffer = make_buffer(path)

      children = []
      buffer
        .source
        .scan(DEFAULT_REGEXP) do |indicator, code, tailch, _rspace|
          match = Regexp.last_match
          character = indicator ? indicator[0] : nil

          start = match.begin(0) + 2 + (character&.size || 0)
          stop = match.end(0) - 2 - (tailch&.size || 0)

          case character
          when "=", nil, "-"
            parsed, parsed_comments = handle_code(buffer, code, start, stop)
            comments.concat(parsed_comments)
            children << parsed unless parsed.nil?
          when "#", "#-"
            comments << handle_comment(buffer, start, stop)
          end
        end

      [root_node(children, buffer), comments]
    end

    def handle_code(buffer, code, start, stop)
      range = ::Parser::Source::Range.new(buffer, start, stop)
      location =
        Parser::Source::Map::Definition.new(
          range.begin,
          range.begin,
          range.begin,
          range.end
        )
      @ruby_parser.parse(code, location: location)
    end

    def handle_comment(buffer, start, stop)
      range = ::Parser::Source::Range.new(buffer, start, stop)
      ::Parser::Source::Comment.new(range)
    end

    def root_node(children, buffer)
      range = ::Parser::Source::Range.new(buffer, 0, buffer.source.size)
      location =
        Parser::Source::Map::Definition.new(
          range.begin,
          range.begin,
          range.begin,
          range.end
        )
      ::Parser::AST::Node.new(:erb, children, location: location)
    end

    # Prism scanner, method called in RubyScanner
    # Tokens that open or close a block of Ruby code, to follow blocks across ERB tags.
    BLOCK_OPENING_TOKENS = %i[
      KEYWORD_DO KEYWORD_DO_BLOCK KEYWORD_IF KEYWORD_UNLESS KEYWORD_WHILE KEYWORD_UNTIL KEYWORD_CASE
      KEYWORD_BEGIN KEYWORD_FOR KEYWORD_DEF KEYWORD_CLASS KEYWORD_MODULE
      BRACE_LEFT BRACE_LEFT_HASH LAMBDA_BEGIN EMBEXPR_BEGIN
    ].to_set.freeze
    BLOCK_CLOSING_TOKENS = %i[KEYWORD_END BRACE_RIGHT EMBEXPR_END].to_set.freeze

    # `render layout: "shared/box" do`, with an optional `|form|` and parentheses.
    RENDER_LAYOUT_BLOCK = /\A\s*render\b\s*\(?\s*layout:\s*(["'])([\w\/]+)\1[^"']*?\bdo\s*(\|[^|]*\|)?\s*\z/

    def prism_parse_file(path)
      occurrences = []
      content = read_file(path)
      depth = 0
      # [depth inside the block, the path its relative keys are resolved against]
      layouts = []

      content.scan(DEFAULT_REGEXP) do |indicator, code, _tailch, _rspace|
        match = Regexp.last_match
        character = indicator ? indicator[0] : nil
        start = match.begin(0) + 2 + (character&.size || 0)
        # Rails resolves relative keys in a block passed to `render layout:` against the layout,
        # since the block runs while the layout is rendered.
        scope_path = layouts.last&.last || path

        case character
        when "=", nil, "-"
          occurrences += process_code(path, code, content, start, scope_path:)
          depth += block_depth_change(code)
          layouts.pop while layouts.any? && layouts.last.first > depth
          layout_path = render_layout_block_path(path, code)
          layouts << [depth, layout_path] if layout_path
        when "#", "#-"
          occurrences += process_comments(path, code, content, start, scope_path:)
        end
      end

      occurrences
    end

    def block_depth_change(code)
      Prism.lex(code, **PRISM_PARSE_OPTIONS).value.sum do |token, _state|
        if BLOCK_OPENING_TOKENS.include?(token.type)
          1
        else
          (BLOCK_CLOSING_TOKENS.include?(token.type) ? -1 : 0)
        end
      end
    end

    # The path of the layout partial that `render layout: "..." do` in a view renders, or nil.
    def render_layout_block_path(path, code)
      layout = RENDER_LAYOUT_BLOCK.match(code)&.[](2)
      views_root, _, view = path.rpartition("app/views/")
      return nil if layout.nil? || view.empty?

      directory, _, name = layout.include?("/") ? layout.rpartition("/") : [File.dirname(view), nil, layout]
      directory = nil if directory == "."
      "#{views_root}app/views/#{[directory, "_#{name}.html.erb"].compact.join("/")}"
    end

    def process_code(path, code, content, start, scope_path: path)
      return [] if code.strip.empty? # skip empty ERB tags

      process_prism_results(scope_path, Prism.parse(code, **PRISM_PARSE_OPTIONS)).map do |key, occurrence|
        [
          key,
          occurrence_from_position(
            path,
            content,
            start + occurrence.pos,
            raw_key: occurrence.raw_key,
            candidate_keys: occurrence.candidate_keys
          )
        ]
      end
    end

    def process_comments(path, code, content, start, scope_path: path)
      return [] if code.strip.empty?

      # ERB comments are not executed, so only the `i18n-tasks-use` magic comments
      # inside them are relevant. Turn every line into a Ruby comment so that
      # commented-out code (e.g. `<%# t("key") %>`) is not reported as used.
      parsed = Prism.parse(code.each_line.map { |line| "##{line.sub(/\A[ \t#]*/, "")}" }.join, **PRISM_PARSE_OPTIONS)
      process_prism_results(scope_path, parsed).map do |key, occurrence|
        [
          key,
          occurrence_from_position(
            path,
            content,
            start + (code.index(key) || occurrence.pos),
            raw_key: occurrence.raw_key,
            candidate_keys: occurrence.candidate_keys
          )
        ]
      end
    end
  end
end
