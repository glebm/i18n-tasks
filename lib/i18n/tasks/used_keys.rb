# frozen_string_literal: true

require "find"
require "i18n/tasks/scanners/pattern_with_scope_scanner"
require "i18n/tasks/scanners/ruby_scanner"
require "i18n/tasks/scanners/erb_ast_scanner"
require "i18n/tasks/scanners/scanner_multiplexer"
require "i18n/tasks/scanners/files/caching_file_finder_provider"
require "i18n/tasks/scanners/files/caching_file_reader"

# Require the pattern mapper even though it's not used by i18n-tasks directly.
# This allows the user to use it in config/i18n-tasks.yml without having to require it.
# See https://github.com/glebm/i18n-tasks/issues/204.
require "i18n/tasks/scanners/pattern_mapper"

module I18n::Tasks
  module UsedKeys # rubocop:disable Metrics/ModuleLength
    SEARCH_DEFAULTS = {
      paths: %w[app/].freeze,
      relative_exclude_method_name_paths: [],
      relative_roots: %w[app/controllers app/helpers app/mailers app/presenters app/views].freeze,
      scanners: [
        ["::I18n::Tasks::Scanners::RubyScanner", {only: %w[*.rb]}],
        ["::I18n::Tasks::Scanners::ErbAstScanner", {only: %w[*.erb]}],
        ["::I18n::Tasks::Scanners::PatternWithScopeScanner", {exclude: %w[*.erb *.rb]}]
      ],
      ast_matchers: [],
      strict: true
    }.freeze

    ALWAYS_EXCLUDE = %w[*.jpg *.jpeg *.png *.gif *.svg *.ico *.eot *.otf *.ttf *.woff *.woff2 *.pdf *.css *.sass *.scss
      *.less *.yml *.json *.zip *.tar.gz *.swf *.flv *.mp3 *.wav *.flac *.webm *.mp4 *.ogg *.opus
      *.webp *.map *.xlsx].freeze

    # Find all keys in the source and return a forest with the keys in absolute form and their occurrences.
    #
    # @param key_filter [String] only return keys matching this pattern.
    # @param strict [Boolean] if true, dynamic keys are excluded (e.g. `t("category.#{ category.key }")`)
    # @param include_raw_references [Boolean] if true, includes reference usages as they appear in the source
    # @return [Data::Tree::Siblings] a forest with a `used` root. For the key tree under it, see {#used_key_tree}.
    def used_tree(key_filter: nil, strict: nil, include_raw_references: false)
      tree = build_used_key_tree(key_filter: key_filter, strict: strict, include_raw_references: include_raw_references)
      used_root(tree, key_filter)
    end

    # The keys used in the source, with the references in the data resolved, as {#used_tree} has them under its `used`
    # root, without the root.
    # @param strict [Boolean, nil] if true, dynamic keys are excluded. True by default, as missing and unused need;
    #   nil uses `search.strict`.
    # @return [Data::Tree::Siblings] a key tree (no `used` root)
    def used_key_tree(strict: true)
      build_used_key_tree(strict: strict)
    end

    # @return [Data::Tree::Siblings] the keys found by the scanners, with their occurrences, under a `used` root.
    def used_in_source_tree(key_filter: nil, strict: nil)
      used_root(used_key_tree_from_source(key_filter: key_filter, strict: strict), key_filter)
    end

    def scanner(strict: nil)
      (@scanner ||= {})[strict?(strict)] ||= begin
        shared_options = search_config.dup
        shared_options.delete(:scanners)
        shared_options[:strict] = strict unless strict.nil?
        log_verbose "Scanners: "
        Scanners::ScannerMultiplexer.new(
          scanners: search_config[:scanners].map do |(class_name, args)|
            if args && args[:strict]
              fail CommandError, "the strict option is global and cannot be applied on the scanner level"
            end

            ActiveSupport::Inflector.constantize(class_name).new(
              config: merge_scanner_configs(shared_options, args || {}),
              file_finder_provider: caching_file_finder_provider,
              file_reader: caching_file_reader,
              parse_cache: parse_cache
            )
          end.tap { |scanners| log_verbose { scanners.map { |s| "  #{s.class.name} #{s.config.inspect}" } * "\n" } }
        )
      end
    end

    def search_config
      @search_config ||= begin
        conf = (config[:search] || {}).deep_symbolize_keys
        if conf[:scanner]
          warn_deprecated "search.scanner is now search.scanners, an array of [ScannerClass, options]"
          conf[:scanners] = [[conf.delete(:scanner)]]
        end
        if conf[:ignore_lines]
          warn_deprecated "search.ignore_lines is no longer a global setting: pass it directly to the pattern scanner."
          conf.delete(:ignore_lines)
        end
        if conf[:include]
          warn_deprecated "search.include is now search.only"
          conf[:only] = conf.delete(:include)
        end
        merge_scanner_configs(SEARCH_DEFAULTS, conf).freeze
      end
    end

    def merge_scanner_configs(a, b)
      a.deep_merge(b).tap do |c|
        %i[scanners paths relative_exclude_method_name_paths relative_roots].each do |key|
          c[key] = a[key] if b[key].blank?
        end
        %i[exclude].each do |key|
          merged = Array(a[key]) + Array(b[key])
          c[key] = merged unless merged.empty?
        end
      end
    end

    def caching_file_finder_provider
      @caching_file_finder_provider ||= Scanners::Files::CachingFileFinderProvider.new(exclude: ALWAYS_EXCLUDE)
    end

    def parse_cache
      @parse_cache ||= Scanners::Files::ParseCache.new
    end

    def caching_file_reader
      @caching_file_reader ||= Scanners::Files::CachingFileReader.new
    end

    # @return [Boolean] whether the key is potentially used in a code expression such as `t("category.#{category_key}")`
    def used_in_expr?(key)
      !!(key =~ expr_key_re)
    end

    private

    def build_used_key_tree(key_filter: nil, strict: nil, include_raw_references: false)
      tree = used_key_tree_from_source(key_filter: key_filter, strict: strict)
      raw_refs, resolved_refs, used_refs = process_references(tree)
      raw_refs.leaves { |node| node.data[:ref_type] = :reference_usage }
      resolved_refs.leaves { |node| node.data[:ref_type] = :reference_usage_resolved }
      used_refs.leaves { |node| node.data[:ref_type] = :reference_usage_key }
      tree.subtract_by_key!(raw_refs)
      # A reference may resolve to keys under a key used in the source: that is about the source, not the locale data,
      # so no warning that a leaf gets children
      tree.merge!(raw_refs, warn: false) if include_raw_references
      tree.merge!(used_refs, warn: false).merge!(resolved_refs, warn: false)
    end

    def used_key_tree_from_source(key_filter: nil, strict: nil)
      keys = used_key_occurrences(strict)
      if key_filter
        key_filter_re = compile_key_pattern(key_filter)
        keys = keys.select { |k| k.key =~ key_filter_re }
      end
      Data::Tree::Siblings.from_key_occurrences(keys)
    end

    # @return [Array<Scanners::Results::KeyOccurrences>] frozen, kept for each strictness
    def used_key_occurrences(strict)
      (@keys_used_in_source_tree ||= {})[strict?(strict)] ||= scanner(strict: strict).keys.freeze
    end

    # Puts the key tree under a `used` root in place, without copying it.
    def used_root(tree, key_filter)
      Data::Tree::Node.new(key: "used", data: {key_filter: key_filter}).tap { |root| root.children = tree.adopt!(root) }
        .to_siblings
    end

    # @param strict [Boolean, nil]
    # @return [Boolean]
    def strict?(strict)
      strict.nil? ? search_config[:strict] : strict
    end

    # keys in the source that end with a ., e.g. t("category.#{ cat.i18n_key }") or t("category." + category.key)
    def expr_key_re
      @expr_key_re ||= compile_key_pattern "{#{expr_key_patterns.values * ","}}"
    end

    # @return [Hash{String => String}] dynamic keys used in the source, mapped to key patterns that match them.
    # @param [String] replacement for interpolated values.
    def expr_key_patterns(replacement: "*:")
      @expr_key_patterns ||= begin
        # disallow patterns with no keys
        ignore_pattern_re = /\A[.#{replacement}]*\z/
        used_in_source_tree(strict: false).key_names.each_with_object({}) do |k, patterns|
          next unless k.end_with?(".") || k =~ /\#{/

          pattern = "#{replace_key_exp(k, replacement)}#{replacement if k.end_with?(".")}"
          patterns[k] = pattern unless pattern =~ ignore_pattern_re
        end
      end
    end

    # Replace interpolations in dynamic keys such as "category.#{category.i18n_key}".
    # @param key [String]
    # @param replacement [String]
    # @return [String]
    def replace_key_exp(key, replacement)
      scanner = StringScanner.new(key)
      braces = []
      result = []
      while (match_until = scanner.scan_until(/(?:#?\{|})/))
        case scanner.matched
        when '#{'
          braces << scanner.matched
          result << match_until[0..-3] if braces.length == 1
        when "}"
          prev_brace = braces.pop
          result << replacement if braces.empty? && prev_brace == '#{'
        else
          braces << "{"
        end
      end
      result << key[scanner.pos..] unless scanner.eos?
      result.join
    end
  end
end
