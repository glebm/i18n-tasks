# frozen_string_literal: true

require "i18n/tasks/scanners/file_scanner"
require "i18n/tasks/scanners/extensions/extension_set"
require "i18n/tasks/scanners/extensions/translation_method"
require "i18n/tasks/scanners/extensions/rails_extensions"
require "i18n/tasks/scanners/prism_scanners/magic_comment"
require "i18n/tasks/scanners/prism_scanners/model_hierarchy"
require "i18n/tasks/scanners/prism_scanners/visitor"
require "prism"

module I18n::Tasks::Scanners
  # Scan for I18n.translate calls using Prism.
  class RubyScanner < FileScanner
    # Only the magic comments need comments attached to nodes, and they all contain this.
    MAGIC_COMMENT_MARKER = "i18n-tasks-use"

    # Prism 2.0 attaches comments to nodes while parsing, and removed ParseResult#attach_comments!
    PRISM_PARSE_OPTIONS = Prism::ParseResult.method_defined?(:attach_comments!) ? {} : {attach_comments: true}

    PRISM_EXTENSIONS_DOC = "https://github.com/glebm/i18n-tasks/blob/main/" \
                           "skills/i18n-tasks-prism-extension/references/prism-extensions.md"

    # A relative key that no extension resolves, as written, e.g. ".title".
    UnresolvedKey = Struct.new(:path, :line_num, :key)

    MODES = %w[rails ruby].freeze

    # @param config [Hash] a scanner's config
    # @return ["rails", "ruby"]
    def self.mode(config)
      # `false` is no mode: it could be a renamed `prism: false`, which asked for the scanner that 2.0 removed
      mode = (config[:mode].nil? || config[:mode] == "") ? "rails" : config[:mode].to_s
      return mode if MODES.include?(mode)

      fail ::I18n::Tasks::CommandError, "search.mode must be \"rails\" or \"ruby\", not #{mode.inspect}"
    end

    def initialize(**args)
      super
      @mode = self.class.mode(config)
      @unresolved_relative_keys = []
      @comment_keys = []
    end

    # Filled by {#keys}.
    # @return [Array<UnresolvedKey>] the relative keys that were skipped, as nothing says what they are relative to.
    attr_reader :unresolved_relative_keys

    # Filled by {#keys}.
    # @return [Array<String>] the keys named in `i18n-tasks-use` comments.
    attr_reader :comment_keys

    protected

    # Extract all occurrences of translate calls from the file at the given path.
    #
    # @return [Array<[key, Results::KeyOccurrence]>] each occurrence found in the file
    def scan_file(path)
      prism_parse_file(path)
    rescue => e
      raise ::I18n::Tasks::CommandError.new(e, "Error scanning #{path}: #{e.message}")
    end

    # Extract all occurrences of translate calls from the file at the given path.
    # @return [Array<[key, Results::KeyOccurrence]>] each occurrence found in the file
    def prism_parse_file(path)
      source = read_file(path)
      options = source.include?(MAGIC_COMMENT_MARKER) ? PRISM_PARSE_OPTIONS : {}
      process_prism_results(path, Prism.parse(source, filepath: path, **options))
    end

    # This method handles only parsing to be able to test it properly.
    # Therefore it cannot handle the parsing itself.
    # @param first_line [Proc] the line of the file that the parsed code starts on, read only for unresolved keys
    def process_prism_results(path, parse_results, first_line: -> { 1 })
      if parse_results.respond_to?(:attach_comments!) && parse_results.source.source.include?(MAGIC_COMMENT_MARKER)
        parse_results.attach_comments!
      end
      comments = parse_results.comments
      parsed = parse_results.value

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

      # Prism can leave some trailing comments unattached to AST nodes
      # (for example, comments right before a method `end`).
      comments.each do |comment|
        next if visitor.processed_magic_comment_ids.include?(comment.object_id)

        program = PrismScanners::MagicComment.parse(comment)
        next if program.nil?

        comment_visitor = I18n::Tasks::Scanners::PrismScanners::Visitor.new(rails:, extensions: prism_extension_set)
        program.accept(comment_visitor)

        parent = visitor.root.enclosing(comment.location.start_offset)
        comment_visitor.process.each do |translation_call|
          parent.add_translation_call(translation_call.with_parent(parent).with_comment_node(comment))
        end
      end

      translation_calls = visitor.process
      return translation_calls if translation_calls.empty?

      record_unresolved_relative_keys(path, translation_calls, first_line)
      translation_calls.filter_map do |translation_call|
        occurrence = translation_call.occurrence(path)
        @comment_keys.concat(occurrence.last.candidate_keys) if occurrence && translation_call.comment
        occurrence
      end
    end

    def record_unresolved_relative_keys(path, translation_calls, first_line)
      unresolved, others = translation_calls.select(&:relative_key?).partition(&:unresolved_relative_key?)
      unresolved.each do |call|
        # A call in a private method of a controller is resolved in the actions that call the method
        next if others.any? { |other| other.node.equal?(call.node) && other.key == call.key && other.comment == call.comment }

        line_num = first_line.call + call.node.location.start_line - 1
        @unresolved_relative_keys << UnresolvedKey.new(path, line_num, call.key)
      end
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
                            "I18n::Tasks::Scanners::Extensions::Extension. See #{PRISM_EXTENSIONS_DOC}"
      end
      unless klass.implements_match? || klass.implements_scopes?
        fail ArgumentError, "search.extensions: #{class_name} must implement #match, #scopes or both. " \
                            "See #{PRISM_EXTENSIONS_DOC}"
      end
      klass
    end
  end
end
