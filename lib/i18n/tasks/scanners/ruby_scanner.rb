# frozen_string_literal: true

require "i18n/tasks/logging"
require "i18n/tasks/scanners/file_scanner"
require "i18n/tasks/scanners/relative_keys"
require "i18n/tasks/scanners/ruby_ast_call_finder"
require "i18n/tasks/scanners/ruby_parser_factory"
require "i18n/tasks/scanners/ast_matchers/default_i18n_subject_matcher"
require "i18n/tasks/scanners/ast_matchers/message_receivers_matcher"
require "i18n/tasks/scanners/ast_matchers/rails_model_matcher"
require "i18n/tasks/scanners/extensions/extension_set"
require "i18n/tasks/scanners/extensions/translation_method"
require "i18n/tasks/scanners/extensions/rails_extensions"
require "i18n/tasks/scanners/prism_extensions/translation_method"
require "i18n/tasks/scanners/prism_extensions/rails_extensions"
require "i18n/tasks/scanners/prism_scanners/model_hierarchy"
require "i18n/tasks/scanners/prism_scanners/visitor"
require "prism"

module I18n::Tasks::Scanners
  # Scan for I18n.translate calls using whitequark/parser primarily and Prism if configured.
  class RubyScanner < FileScanner
    MAGIC_COMMENT_SKIP_PRISM = "i18n-tasks-skip-prism"
    include RelativeKeys
    include AST::Sexp
    include ::I18n::Tasks::Logging

    MAGIC_COMMENT_PREFIX = /\A.\s*i18n-tasks-use\s+/
    # Only the magic comments need comments attached to nodes, and they all contain this.
    MAGIC_COMMENT_MARKER = "i18n-tasks-"

    # Prism 2.0 attaches comments to nodes while parsing, and removed ParseResult#attach_comments!
    PRISM_PARSE_OPTIONS = Prism::ParseResult.method_defined?(:attach_comments!) ? {} : {attach_comments: true}

    PRISM_EXTENSIONS_DOC = "https://github.com/glebm/i18n-tasks/blob/main/" \
                           "skills/i18n-tasks-prism-extension/references/prism-extensions.md"

    # The name the deprecation warning of the whitequark/parser scanner is kept under, see {Logging}
    PARSER_SCANNER = "whitequark/parser scanner"
    BUILT_IN_AST_MATCHERS = %w[
      I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher
      I18n::Tasks::Scanners::AstMatchers::DefaultI18nSubjectMatcher
    ].freeze

    MODES = %w[rails ruby].freeze

    # The Prism mode of a config, from `mode`, or else from the deprecated `prism`, where anything but "ruby" is "rails".
    #
    # @param config [Hash] a scanner's config, or the `search` config
    # @return ["rails", "ruby", nil] nil for the whitequark/parser scanner
    def self.mode(config)
      mode = config[:mode].presence&.to_s
      return ((config[:prism] == "ruby") ? "ruby" : "rails") if mode.nil? && config[:prism].present?
      return mode if mode.nil? || MODES.include?(mode)

      fail ::I18n::Tasks::CommandError, "search.mode must be \"rails\" or \"ruby\", not #{mode.inspect}"
    end

    def initialize(**args)
      super
      @mode = self.class.mode(config)
    end

    protected

    # Extract all occurrences of translate calls from the file at the given path.
    #
    # @return [Array<[key, Results::KeyOccurrence]>] each occurrence found in the file
    def scan_file(path)
      warn_parser_deprecations
      if @mode
        prism_parse_file(path)
      else
        ast_parser_parse_file(path)
      end
    rescue => e
      raise ::I18n::Tasks::CommandError.new(e, "Error scanning #{path}: #{e.message}")
    end

    # Warns, once per process, about what i18n-tasks 2.0 removes with the whitequark/parser scanner.
    def warn_parser_deprecations
      return if @parser_deprecations_checked

      @parser_deprecations_checked = true
      @mode ? warn_prism_setting : warn_parser_scanner
      warn_ast_matchers
      warn_relative_roots unless @mode
    end

    def warn_parser_scanner
      return unless first_deprecation_warning?(PARSER_SCANNER)

      warn_deprecated "i18n-tasks 2.0 will scan Ruby and ERB files with Prism only, and drop the whitequark/parser " \
                      "scanner used now. To switch to Prism, set `mode: \"rails\"` under `search` in " \
                      "config/i18n-tasks.yml, or `mode: \"ruby\"` without Rails. This can change which keys are " \
                      "reported as unused, so follow the steps in #{UPGRADING_DOC}"
    end

    def warn_prism_setting
      return if config[:prism].blank? || !first_deprecation_warning?("search.prism")

      warn_deprecated "`search.prism` will be removed in i18n-tasks 2.0. Use `mode: \"#{@mode}\"` instead. See #{UPGRADING_DOC}"
    end

    # Prism does not read these settings, so they are reported with `search.mode` too.
    def warn_ast_matchers
      settings = %i[ast_matchers receiver_messages].select { |name| config[name].present? }
      return if settings.empty? || !first_deprecation_warning?("search.ast_matchers")

      custom = Array(config[:ast_matchers]).map { |name| name.to_s.delete_prefix("::") } - BUILT_IN_AST_MATCHERS
      replacement =
        if custom.empty? && settings == %i[ast_matchers]
          "`mode: \"rails\"` finds the keys of the built-in matchers itself."
        else
          "Use a Prism extension in `search.extensions` instead#{" of #{custom.join(", ")}" if custom.any?}."
        end
      warn_deprecated "#{settings.map { |name| "`search.#{name}`" }.join(" and ")} will be removed in i18n-tasks 2.0. " \
                      "#{replacement} See #{UPGRADING_DOC}"
    end

    def warn_relative_roots
      # Engines have the default folders under their own, e.g. `engine/app/views`
      default = ::I18n::Tasks::UsedKeys::SEARCH_DEFAULTS[:relative_roots]
      custom = Array(config[:relative_roots]).reject { |root| root.chomp("/").end_with?(*default) }
      return if custom.empty? || !first_deprecation_warning?("search.relative_roots")

      names = "#{custom.first(3).join(", ")}#{", …" if custom.size > 3}"
      warn_deprecated "i18n-tasks 2.0 will not use `search.relative_roots` (#{names}) for Ruby and ERB files. " \
                      "`mode: \"rails\"` resolves relative keys in views, ViewComponents, controllers and " \
                      "mailers without it. For other folders, use a Prism extension with `scopes`. " \
                      "See #{UPGRADING_DOC}"
    end

    def warn_skip_prism(path)
      return unless first_deprecation_warning?(MAGIC_COMMENT_SKIP_PRISM)

      warn_deprecated "i18n-tasks 2.0 will ignore `#{MAGIC_COMMENT_SKIP_PRISM}` comments, as in #{path}, and scan " \
                      "these files with Prism. Remove the comment to see which keys change. See #{UPGRADING_DOC}"
    end

    def ast_parser_parse_file(path)
      setup_ast_parser
      ast, comments = @parse_cache.fetch([self.class, path]) { path_to_ast_and_comments(path) }

      ast_to_occurences(ast) + comments_to_occurences(path, ast, comments)
    end

    # Parse file on path and returns AST and comments.
    #
    # @param path Path to file to parse
    # @return [{Parser::AST::Node}, [Parser::Source::Comment]]
    def path_to_ast_and_comments(path)
      @parser.reset
      @parser.parse_with_comments(make_buffer(path))
    end

    # Create an {Parser::Source::Buffer} with the given contents.
    # The contents are assigned a {Parser::Source::Buffer#raw_source}.
    #
    # @param path [String] Path to assign as the buffer name.
    # @param contents [String]
    # @return [Parser::Source::Buffer] file contents
    def make_buffer(path, contents = read_file(path))
      Parser::Source::Buffer.new(path).tap do |buffer|
        buffer.raw_source = contents
      end
    end

    # Convert an array of {Parser::Source::Comment} to occurrences.
    #
    # @param path Path to file
    # @param ast Parser::AST::Node
    # @param comments [Parser::Source::Comment]
    # @return [nil, [key, Occurrence]] full absolute key name and the occurrence.
    def comments_to_occurences(path, ast, comments)
      magic_comments = comments.select { |comment| comment.text =~ MAGIC_COMMENT_PREFIX }
      comment_to_node = Parser::Source::Comment.associate_locations(ast, magic_comments).tap do |h|
        h.transform_values!(&:first)
      end.invert

      magic_comments.flat_map do |comment|
        @parser.reset
        associated_node = comment_to_node[comment]
        ast = @parser.parse(make_buffer(path, comment.text.sub(MAGIC_COMMENT_PREFIX, "").split(/\s+(?=t)/).join("; ")))
        calls = RubyAstCallFinder.new.collect_calls(ast)
        results = []

        # method_name is not available at this stage
        calls.each do |(send_node, _method_name)|
          @matchers.each do |matcher|
            result = matcher.convert_to_key_occurrences(
              send_node,
              nil,
              location: associated_node || comment.location
            )
            next unless result

            if result.is_a?(Array) && result.first.is_a?(Array)
              results.concat(result)
            else
              results << result
            end
          end
        end

        results
      end
    end

    # Convert {Parser::AST::Node} to occurrences.
    #
    # @param ast {Parser::Source::Comment}
    # @return [nil, [key, Occurrence]] full absolute key name and the occurrence.
    def ast_to_occurences(ast)
      calls = RubyAstCallFinder.new.collect_calls(ast)
      results = []
      calls.each do |send_node, method_name|
        @matchers.each do |matcher|
          result = matcher.convert_to_key_occurrences(send_node, method_name)
          next unless result

          if result.is_a?(Array) && result.first.is_a?(Array)
            results.concat(result)
          else
            results << result
          end
        end
      end

      results
    end

    def setup_ast_parser
      @parser ||= RubyParserFactory.create_parser
      @magic_comment_parser ||= RubyParserFactory.create_parser
      setup_ast_matchers
    end

    def setup_ast_matchers
      return if defined?(@matchers)

      if config[:receiver_messages]
        @matchers = config[:receiver_messages].map do |receiver, message|
          AstMatchers::MessageReceiversMatcher.new(
            receivers: [receiver],
            message: message,
            scanner: self
          )
        end
      else
        @matchers = %i[t t! translate translate!].map do |message|
          AstMatchers::MessageReceiversMatcher.new(
            receivers: [
              AST::Node.new(:const, [nil, :I18n]),
              AST::Node.new(:const, [AST::Node.new(:cbase), :I18n]),
              nil
            ],
            message: message,
            scanner: self
          )
        end

        Array(config[:ast_matchers]).each do |class_name|
          @matchers << ActiveSupport::Inflector.constantize(class_name).new(scanner: self)
        end
      end
    end

    # ---------- Prism parser below ----------

    # Extract all occurrences of translate calls from the file at the given path.
    # @return [Array<[key, Results::KeyOccurrence]>] each occurrence found in the file
    def prism_parse_file(path)
      source = read_file(path)
      options = source.include?(MAGIC_COMMENT_MARKER) ? PRISM_PARSE_OPTIONS : {}
      process_prism_results(path, Prism.parse(source, filepath: path, **options))
    end

    # This method handles only parsing to be able to test it properly.
    # Therefore it cannot handle the parsing itself.
    def process_prism_results(path, parse_results)
      if parse_results.respond_to?(:attach_comments!) && parse_results.source.source.include?(MAGIC_COMMENT_MARKER)
        parse_results.attach_comments!
      end
      comments = parse_results.comments
      parsed = parse_results.value

      # Check for magic comment to skip prism parsing, fallback to Parser AST
      if skip_prism_comment?(comments)
        warn_skip_prism(path)
        return ast_parser_parse_file(path)
      end

      rails = prism_rails?
      visitor = I18n::Tasks::Scanners::PrismScanners::Visitor.new(
        rails:,
        file_path: path,
        model_hierarchy: -> { prism_model_hierarchy(parsed) },
        extensions: prism_extension_set,
        scopes_extensions: prism_scopes_extensions,
        context: (@prism_match_context ||= Extensions::Context.new(node: nil))
      )
      parsed.accept(visitor)

      translation_calls = visitor.process

      # Prism can leave some trailing comments unattached to AST nodes
      # (for example, comments right before a method `end`).
      comments.each do |comment|
        next if visitor.processed_magic_comment_ids.include?(comment.object_id)

        content = comment.respond_to?(:slice) ? comment.slice : comment.location.slice
        next unless MAGIC_COMMENT_PREFIX.match?(content)

        payload = content.sub(MAGIC_COMMENT_PREFIX, "").delete("#").strip
        parsed_comment = Prism.parse(payload)
        next if parsed_comment.respond_to?(:errors) && parsed_comment.errors.any?

        comment_visitor = I18n::Tasks::Scanners::PrismScanners::Visitor.new(rails:, extensions: prism_extension_set)
        parsed_comment.value.accept(comment_visitor)

        comment_visitor.process.each do |translation_call|
          translation_calls << translation_call.with_node(comment).with_plural(nil)
        end
      end

      translation_calls.filter_map { |translation_call| translation_call.occurrence(path) }
    end

    def prism_model_hierarchy(parsed)
      return PrismScanners::ModelHierarchy.new.add_ast(parsed) if config[:paths].blank?

      @parse_cache.fetch_persistent([PrismScanners::ModelHierarchy, config[:paths], config[:exclude]]) do
        hierarchy = PrismScanners::ModelHierarchy.new
        finder = @file_finder_provider.get(**config.slice(:paths, :exclude), only: %w[*.rb])
        finder.find_files.each do |file_path|
          source = read_file(file_path)
          next unless (source.valid_encoding? ? source : source.b).match?(/\bclass\b/)

          hierarchy.add_ast(Prism.parse(source).value)
        end
        hierarchy
      end
    end

    def prism_rails?
      @mode != "ruby"
    end

    # The extensions of `search.extensions` that implement #scopes, then, with `mode: "rails"`, the built-in ones.
    #
    # @return [Array<Extensions::Extension>]
    def prism_scopes_extensions
      @prism_scopes_extensions ||= begin
        built_in = prism_rails? ? Extensions::RailsExtensions::ALL.map { |klass| klass.new(scanner: self) } : []
        (prism_extensions.select { |extension| extension.class.implements_scopes? } + built_in).freeze
      end
    end

    # The translation calls (TranslationMethod), then the extensions of `search.extensions` that implement #match, read with this scanner's
    # `search.strict`.
    #
    # @return [Extensions::ExtensionSet]
    def prism_extension_set
      @prism_extension_set ||= Extensions::ExtensionSet.new([Extensions::TranslationMethod.new(scanner: self),
        *prism_extensions.select { |extension| extension.class.implements_match? }])
    end

    # One instance of each class in `search.extensions`.
    #
    # @return [Array<Extensions::Extension>]
    def prism_extensions
      @prism_extensions ||= Array(config[:extensions]).map do |class_name|
        prism_extension_class(class_name.to_s).new(scanner: self)
      end
    end

    # @return [Class<Extensions::Extension>] the class of a `search.extensions` entry.
    def prism_extension_class(class_name)
      klass = ActiveSupport::Inflector.constantize(class_name)
      unless klass <= Extensions::Extension
        fail ArgumentError, "search.extensions: #{class_name} must be a subclass of " \
                            "I18n::Tasks::Scanners::Extensions::Extension. AST matchers for the whitequark/parser " \
                            "scanner go in `search.ast_matchers`. See #{PRISM_EXTENSIONS_DOC}"
      end
      unless klass.implements_match? || klass.implements_scopes?
        fail ArgumentError, "search.extensions: #{class_name} must implement #match, #scopes or both. " \
                            "See #{PRISM_EXTENSIONS_DOC}"
      end
      warn_node_format(class_name) if klass < PrismExtensions::NodeFormat
      klass
    end

    def warn_node_format(class_name)
      return unless first_deprecation_warning?("search.extensions: #{class_name}")

      warn_deprecated "search.extensions: #{class_name} is a subclass of a PrismExtensions class, which i18n-tasks 2.0 " \
                      "will remove. Use the class of the same name in I18n::Tasks::Scanners::Extensions. Its #match " \
                      "gets a call instead of a Prism node: #{PRISM_EXTENSIONS_DOC}#porting-from-prismextensions"
    end

    def skip_prism_comment?(comments)
      comments.any? do |comment|
        content =
          comment.respond_to?(:slice) ? comment.slice : comment.location.slice
        content.include?(MAGIC_COMMENT_SKIP_PRISM)
      end
    end
  end

  class RubyAstScanner < RubyScanner
    def initialize(**args)
      warn_deprecated("RubyAstScanner is deprecated, use RubyScanner instead")
      super
    end
  end

  class PrismScanner < RubyScanner
    def initialize(**args)
      warn_deprecated('PrismScanner is deprecated, use RubyScanner with mode: "rails" or mode: "ruby" instead')
      super
    end
  end
end
