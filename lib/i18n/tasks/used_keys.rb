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
      mode: "rails",
      extensions: [],
      strict: true
    }.freeze

    ALWAYS_EXCLUDE = %w[*.jpg *.jpeg *.png *.gif *.svg *.ico *.eot *.otf *.ttf *.woff *.woff2 *.pdf *.css *.sass *.scss
      *.less *.yml *.json *.zip *.tar.gz *.swf *.flv *.mp3 *.wav *.flac *.webm *.mp4 *.ogg *.opus
      *.webp *.map *.xlsx].freeze

    # Settings that i18n-tasks 2.0 removed, and what to do instead. They fail rather than being ignored: without them,
    # keys that the app uses could look unused, and `remove-unused` would delete them.
    REMOVED_SEARCH_SETTINGS = {
      scanner: "use `search.scanners`, a list of [ScannerClass, options]",
      include: "rename it to `search.only`",
      ignore_lines: "set it as an option of the pattern scanner in `search.scanners`",
      exclude_method_name_paths: "rename it to `search.relative_exclude_method_name_paths`"
    }.freeze

    # Removed with the whitequark/parser scanner. They could also be set for one of `search.scanners`.
    REMOVED_PARSER_SETTINGS = {
      prism: "rename it to `search.mode`, with the value \"rails\" or \"ruby\"",
      ast_matchers: "remove it if it lists only RailsModelMatcher and DefaultI18nSubjectMatcher, which `mode: \"rails\"` " \
                    "replaces. Port your own matchers to `search.extensions`",
      receiver_messages: "use an extension in `search.extensions`"
    }.freeze

    # How many places the warning about unresolved relative keys lists
    UNRESOLVED_KEYS_SHOWN = 5

    REMOVED_SCANNERS = /\A(?:::)?I18n::Tasks::Scanners::(?:RubyAst|Prism)Scanner\z/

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
    # @param references [Boolean] false for the keys as they are in the source
    # @return [Data::Tree::Siblings] a key tree (no `used` root)
    def used_key_tree(strict: true, references: true)
      references ? build_used_key_tree(strict: strict) : used_key_tree_from_source(strict: strict)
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
        merge_scanner_configs(SEARCH_DEFAULTS, conf).freeze.tap { |merged| fail_on_removed_search_settings!(conf, merged[:scanners]) }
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

    # Until 2.0, Ruby and ERB files were read with another scanner when `mode` was not set. Prism can miss keys that it
    # found, so nothing is removed before the project has set `mode`, which the upgrade steps say to do after comparing.
    def fail_unless_search_mode_set!
      scanners = search_config[:scanners]
      return if prism_configs_without_mode((config[:search] || {}).deep_symbolize_keys, scanners).empty?

      fail CommandError, "remove-unused needs `search.mode` in config/i18n-tasks.yml, as i18n-tasks 2.0 may find other keys " \
                         "than 1.x did. If you upgraded from 1.x, first follow #{Logging::UPGRADING_DOC}. Then set " \
                         "`mode: \"rails\"`, or `mode: \"ruby\"` without Rails, under `search`"
    end

    # The relative keys in the source that cannot be resolved, for the caller to report: the scan no longer warns about them.
    # Not those that an `i18n-tasks-use` comment names. See {Scanners::ScannerMultiplexer#unresolved_relative_keys}.
    # @return [Array<Scanners::RubyScanner::UnresolvedKey>]
    def unresolved_relative_keys
      @warned_unresolved_relative_keys = true
      used_key_occurrences(true)
      scanner = scanner(strict: true)
      # A scanner of your own may have only #keys
      scanner.respond_to?(:unresolved_relative_keys) ? scanner.unresolved_relative_keys : []
    end

    # @api private
    # @param unresolved [Array<Scanners::RubyScanner::UnresolvedKey>] not empty
    # @param limit [Integer] how many places to list
    # @return [String] which keys cannot be resolved, and what to do about it
    def unresolved_relative_keys_message(unresolved, limit: unresolved.size)
      places = unresolved.first(limit).map { |u| "  #{u.path}:#{u.line_num} #{u.key}" }
      places << "  and #{unresolved.size - limit} more" if unresolved.size > limit
      "Could not resolve #{unresolved.size} relative #{(unresolved.size == 1) ? "key" : "keys"}. The full keys " \
        "may look unused, and `remove-unused` would delete them:\n#{places.join("\n")}\n" \
        "Use the full key, or name it in a comment: `# i18n-tasks-use t(\"users.show.title\")`. For a folder such " \
        "as app/cells, add an extension with `scopes`: #{Scanners::RubyScanner::PRISM_EXTENSIONS_DOC}#scopes"
    end

    # @return [Boolean] whether the key is potentially used in a code expression such as `t("category.#{category_key}")`
    def used_in_expr?(key)
      !!(key =~ expr_key_re)
    end

    private

    # @param conf [Hash] the `search` config, without the defaults
    # @param scanners [Array<[String, Hash]>] with the scanners added by {Tasks.add_scanner}
    def fail_on_removed_search_settings!(conf, scanners)
      scanner_options = scanners.filter_map { |(_class_name, options)| options }
      removed = REMOVED_SEARCH_SETTINGS.merge(REMOVED_PARSER_SETTINGS).filter_map do |name, advice|
        configs = REMOVED_PARSER_SETTINGS.key?(name) ? [conf, *scanner_options] : [conf]
        "- `search.#{name}`: #{advice}" if configs.any? { |config| setting_present?(config[name]) }
      end
      removed << "- `relative_roots`: move it under `search`" if setting_present?(config[:relative_roots])
      removed.concat(scanners.filter_map { |(class_name, _options)|
        "- `#{class_name}` in `search.scanners`: use `::I18n::Tasks::Scanners::RubyScanner`" if REMOVED_SCANNERS.match?(class_name.to_s)
      })
      fail_on_unread_relative_roots!(conf, scanners) if removed.empty?
      return if removed.empty?

      fail CommandError, "i18n-tasks 2.0 removed these settings, which are in your i18n-tasks config:\n" \
                         "#{removed.join("\n")}\nSee #{Logging::UPGRADING_DOC}"
    end

    # Prism does not read these settings. Without `mode`, the project has not switched to Prism in 1.4, so say it here:
    # keys used relative to one of its own folders, such as `app/cells`, would look unused.
    # Each scanner is checked with its own options, as those override the shared ones.
    def fail_on_unread_relative_roots!(conf, scanners)
      unread = prism_configs_without_mode(conf, scanners).flat_map do |config|
        # Engines have the default folders under their own, e.g. `engine/app/views`
        roots = Array(config[:relative_roots]).reject { |root| root.chomp("/").end_with?(*SEARCH_DEFAULTS[:relative_roots]) }
        excluded = Array(config[:relative_exclude_method_name_paths]).compact
        [("`search.relative_roots` (#{roots.join(", ")})" if roots.any?),
          ("`search.relative_exclude_method_name_paths` (#{excluded.join(", ")})" if excluded.any?)].compact
      end.uniq
      return if unread.empty?

      fail CommandError, "i18n-tasks 2.0 does not use #{unread.join(" and ")} for Ruby and ERB files, " \
                         "so keys used there could look unused. Follow #{Logging::UPGRADING_DOC}, then set `mode: \"rails\"` " \
                         "or `mode: \"ruby\"` under `search`"
    end

    # @return [Array<Hash>] the config of each scanner that reads files with Prism, where the project did not set `mode`
    def prism_configs_without_mode(conf, scanners)
      scanners.filter_map do |(class_name, options)|
        config = merge_scanner_configs(conf, options || {})
        config if !setting_present?(config[:mode]) && prism_scanner?(class_name)
      end
    end

    # @return [Boolean] whether the scanner of `search.scanners` reads files with Prism. An unknown class fails later.
    def prism_scanner?(class_name)
      klass = ActiveSupport::Inflector.safe_constantize(class_name.to_s)
      klass.is_a?(Class) && klass <= Scanners::RubyScanner
    end

    # `false` counts: `prism: false` asked for something too.
    def setting_present?(value)
      !value.nil? && !(value.respond_to?(:empty?) && value.empty?)
    end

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
      scanned_key_occurrences(strict).first
    end

    # The calls that may look keys up with `count:` without using them, from the strict scan, for `missing`.
    # See {Scanners::Results::Occurrence#hint}.
    # @return [Array<Scanners::Results::KeyOccurrences>] frozen
    def plural_hint_occurrences
      scanned_key_occurrences(true).last
    end

    # @return [Array(Array<Scanners::Results::KeyOccurrences>, Array<Scanners::Results::KeyOccurrences>)] the used keys
    #   and the hints, frozen, kept for each strictness
    def scanned_key_occurrences(strict)
      (@keys_used_in_source_tree ||= {})[strict?(strict)] ||= begin
        used = []
        hints = []
        scanner = scanner(strict: strict)
        found = scanner.keys
        # A scanner of your own may have only #keys
        warn_unresolved_relative_keys(scanner.unresolved_relative_keys) if scanner.respond_to?(:unresolved_relative_keys)
        found.each do |key_occurrences|
          occurrences = key_occurrences.occurrences
          # Most keys have no hints: keep them as they are
          next used << key_occurrences if occurrences.none?(&:hint)

          hinted, own = occurrences.partition(&:hint)
          used << Scanners::Results::KeyOccurrences.new(key: key_occurrences.key, occurrences: own) if own.any?
          hints << Scanners::Results::KeyOccurrences.new(key: key_occurrences.key, occurrences: hinted)
        end
        [used.freeze, hints.freeze].freeze
      end
    end

    # Warns once, although commands such as `unused` scan twice, with and without `strict`.
    # @param unresolved [Array<Scanners::RubyScanner::UnresolvedKey>]
    def warn_unresolved_relative_keys(unresolved)
      return if unresolved.empty? || @warned_unresolved_relative_keys

      @warned_unresolved_relative_keys = true
      log_warn unresolved_relative_keys_message(unresolved, limit: UNRESOLVED_KEYS_SHOWN)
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
    # @param [String] replacement for interpolated values.
    def expr_key_re(replacement: "*:")
      @expr_key_re ||= begin
        # disallow patterns with no keys
        ignore_pattern_re = /\A[.#{replacement}]*\z/
        # Not from the key tree, where a key above another used key is no leaf: `a.#{x}` next to `a.#{x}.title`
        # With the candidate keys: `t(".#{x}")` in a controller may be `users.show.#{x}` or `users.#{x}`
        used = used_key_occurrences(false).flat_map { |k| [k.key, *k.occurrences.flat_map { |occ| occ.candidate_keys || [] }] }
        patterns = used.uniq.select do |k|
          k.end_with?(".") || k =~ /\#{/
        end.map do |k|
          pattern = "#{replace_key_exp(k, replacement)}#{replacement if k.end_with?(".")}"
          next if pattern =~ ignore_pattern_re

          pattern
        end.compact
        compile_key_pattern "{#{patterns * ","}}"
      end
    end

    # Replace interpolations in dynamic keys such as "category.#{category.i18n_key}".
    # @param key [String]
    # @param replacement [String]
    # @return [String]
    def replace_key_exp(key, replacement)
      braces = []
      result = []
      key.split(/(#\{|[{}])/).each_slice(2) do |text, brace|
        case brace
        when '#{'
          braces << brace
          result << text if braces.length == 1
        when "}"
          prev_brace = braces.pop
          result << replacement if braces.empty? && prev_brace == '#{'
        when "{"
          braces << brace
        when nil
          result << text
        end
      end
      result.join
    end
  end
end
