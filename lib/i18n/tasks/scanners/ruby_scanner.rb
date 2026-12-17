# frozen_string_literal: true

require "i18n/tasks/logging"
require "i18n/tasks/scanners/file_scanner"
require "i18n/tasks/scanners/relative_keys"
require "i18n/tasks/scanners/ruby_ast_call_finder"
require "i18n/tasks/scanners/ruby_parser_factory"
require "i18n/tasks/scanners/ast_matchers/default_i18n_subject_matcher"
require "i18n/tasks/scanners/ast_matchers/message_receivers_matcher"
require "i18n/tasks/scanners/ast_matchers/rails_model_matcher"
require "i18n/tasks/scanners/prism_matchers/matcher_set"
require "i18n/tasks/scanners/prism_matchers/translate_matcher"
require "i18n/tasks/scanners/prism_matchers/rails_key_scopes"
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

    PRISM_EXTENSIONS_DOC = "https://github.com/glebm/i18n-tasks/blob/main/doc/prism-extensions.md"

    @warned = Set.new
    class << self
      # Messages already logged by #warn_once, shared by all the Ruby and ERB scanners.
      def warned
        RubyScanner.instance_variable_get(:@warned)
      end
    end

    protected

    # Extract all occurrences of translate calls from the file at the given path.
    #
    # @return [Array<[key, Results::KeyOccurrence]>] each occurrence found in the file
    def scan_file(path)
      if config[:prism]
        prism_parse_file(path)
      else
        ast_parser_parse_file(path)
      end
    rescue => e
      raise ::I18n::Tasks::CommandError.new(e, "Error scanning #{path}: #{e.message}")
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
          matcher_class = ActiveSupport::Inflector.constantize(class_name)
          if matcher_class <= PrismMatchers::Extension
            warn_once(prism_matcher_skipped_warning("search.ast_matchers: #{class_name} is a Prism extension"))
            next
          end
          @matchers << matcher_class.new(scanner: self)
        end
        if Array(config[:extensions]).any?
          warn_once(prism_matcher_skipped_warning("search.extensions is for the Prism scanner"))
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
      return ast_parser_parse_file(path) if skip_prism_comment?(comments)

      rails = prism_rails?
      visitor = I18n::Tasks::Scanners::PrismScanners::Visitor.new(
        rails:,
        file_path: path,
        model_hierarchy: -> { prism_model_hierarchy(parsed) },
        matchers: prism_matchers,
        builtin_matchers: prism_builtin_matchers,
        key_scopes: prism_key_scopes,
        context: (@prism_match_context ||= PrismMatchers::Context.new(node: nil))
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

        comment_visitor = I18n::Tasks::Scanners::PrismScanners::Visitor.new(rails:, matchers: prism_matchers)
        parsed_comment.value.accept(comment_visitor)

        comment_visitor.process.each do |translation_call|
          translation_calls << translation_call.with_node(comment)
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
      config[:prism] != "ruby"
    end

    # The translation calls, read with this scanner's `search.strict`.
    #
    # @return [PrismMatchers::MatcherSet]
    def prism_builtin_matchers
      @prism_builtin_matchers ||= PrismMatchers::MatcherSet.new([PrismMatchers::TranslateMatcher.new(scanner: self)])
    end

    # The key scopes of `search.extensions`, then, with `prism: "rails"`, the built-in ones.
    #
    # @return [Array<PrismMatchers::Extension>]
    def prism_key_scopes
      @prism_key_scopes ||= begin
        built_in = prism_rails? ? PrismMatchers::RailsKeyScopes::ALL.map { |klass| klass.new(scanner: self) } : []
        (prism_extensions.select { |extension| extension.class.key_scope? } + built_in).freeze
      end
    end

    # The matchers of `search.extensions`, which the Prism scanner runs besides its built-in TranslateMatcher.
    #
    # @return [PrismMatchers::MatcherSet]
    def prism_matchers
      @prism_matchers ||= PrismMatchers::MatcherSet.new(prism_extensions.select { |extension| extension.class.matcher? })
    end

    # One instance of each class in `search.extensions`, then of each Prism extension in `search.ast_matchers`
    # (deprecated). Logs a warning for each configured extension that the Prism scanner does not support.
    #
    # @return [Array<PrismMatchers::Extension>]
    def prism_extensions
      @prism_extensions ||= begin
        if config[:receiver_messages]
          warn_once("search.receiver_messages is not used by the Prism scanner. For your own translation methods, " \
                    "subclass I18n::Tasks::Scanners::PrismMatchers::TranslateMatcher and list it in " \
                    "`search.extensions`. See #{PRISM_EXTENSIONS_DOC}")
        end
        names = Array(config[:extensions]).map(&:to_s)
        legacy = (Array(config[:ast_matchers]).map(&:to_s) - names).filter_map { |name| ast_matchers_entry(name) }
        names.map { |class_name| prism_extension_class(class_name) }.concat(legacy).map { |klass| klass.new(scanner: self) }
      end
    end

    # @return [Class<PrismMatchers::Extension>] the class of a `search.extensions` entry.
    def prism_extension_class(class_name)
      klass = ActiveSupport::Inflector.constantize(class_name)
      unless klass <= PrismMatchers::Extension
        fail ArgumentError, "search.extensions: #{class_name} must be a subclass of " \
                            "I18n::Tasks::Scanners::PrismMatchers::Extension. Matchers for the whitequark/parser " \
                            "scanner go in `search.ast_matchers`. See #{PRISM_EXTENSIONS_DOC}"
      end
      unless klass.matcher? || klass.key_scope?
        fail ArgumentError, "search.extensions: #{class_name} must implement #match, #scopes or both. " \
                            "See #{PRISM_EXTENSIONS_DOC}"
      end
      klass
    end

    # @return [Class<PrismMatchers::Extension>, nil] the Prism extension of an `ast_matchers` entry, or nil.
    def ast_matchers_entry(class_name) # rubocop:disable Metrics/MethodLength
      klass = ActiveSupport::Inflector.constantize(class_name)
      if klass <= PrismMatchers::Extension
        deprecate_once("search.ast_matchers: #{class_name} is a Prism extension. Listing Prism extensions in " \
                       "`search.ast_matchers`, or adding them with `I18n::Tasks.add_ast_matcher`, is deprecated: " \
                       "list them in `search.extensions`, or add them with `I18n::Tasks.add_extension`.")
        prism_extension_class(class_name)
      elsif [AstMatchers::RailsModelMatcher, AstMatchers::DefaultI18nSubjectMatcher].include?(klass)
        # Handled by the visitor in Rails mode.
        unless prism_rails?
          warn_once("search.ast_matchers: #{class_name} is only supported by the Prism scanner with " \
                    "`prism: \"rails\"`, and is ignored with `prism: \"ruby\"`. See #{PRISM_EXTENSIONS_DOC}")
        end
      else
        replacement = if klass <= AstMatchers::MessageReceiversMatcher
          "I18n::Tasks::Scanners::PrismMatchers::TranslateMatcher"
        else
          "I18n::Tasks::Scanners::PrismMatchers::BaseMatcher"
        end
        warn_once("search.ast_matchers: #{class_name} is a whitequark/parser matcher and is ignored by the Prism " \
                  "scanner. Port it to a subclass of #{replacement} and list it in `search.extensions`, see " \
                  "#{PRISM_EXTENSIONS_DOC}")
      end
    end

    # @param subject [String] what is skipped, e.g. "search.ast_matchers: Foo is a Prism matcher".
    def prism_matcher_skipped_warning(subject)
      if config[:prism]
        "#{subject} and is not run on files scanned with the whitequark/parser scanner (`i18n-tasks-skip-prism`). " \
          "See #{PRISM_EXTENSIONS_DOC}"
      else
        "#{subject} and is only used with `prism:` set. See #{PRISM_EXTENSIONS_DOC}"
      end
    end

    def deprecate_once(message)
      return if RubyScanner.warned.include?(message)

      RubyScanner.warned << message
      warn_deprecated(message)
    end

    def warn_once(message)
      return if RubyScanner.warned.include?(message)

      RubyScanner.warned << message
      log_warn(message)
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
      warn_deprecated('PrismScanner is deprecated, use RubyScanner with prism: "rails" or prism: "ruby" instead')
      super
    end
  end
end
