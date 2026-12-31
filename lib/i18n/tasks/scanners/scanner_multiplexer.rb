# frozen_string_literal: true

require "i18n/tasks/scanners/scanner"

module I18n::Tasks::Scanners
  # Run multiple {Scanner Scanners} and merge their results.
  class ScannerMultiplexer < Scanner
    # @param scanners [Array<Scanner>]
    def initialize(scanners:)
      super()
      @scanners = scanners
      @comment_keys = []
    end

    # Collect the results of all the scanners. Occurrences of a key from multiple scanners are merged.
    #
    # @return (see Scanner#keys)
    def keys
      results = @scanners.map(&:keys)
      @comment_keys = @scanners.zip(results).flat_map do |scanner, keys|
        scanner.is_a?(RubyScanner) ? scanner.comment_keys : pattern_comment_keys(keys)
      end
      Results::KeyOccurrences.merge_keys results.flatten(1)
    end

    # A comment in any file counts: the key of a helper is often named in the views that use it
    def unresolved_relative_keys
      @scanners.grep(RubyScanner).flat_map(&:unresolved_relative_keys).uniq.reject do |unresolved|
        @comment_keys.any? { |key| key.end_with?(unresolved.key) }
      end
    end

    private

    def pattern_comment_keys(keys)
      keys.select { |k| k.occurrences.any? { |o| o.line&.include?(RubyScanner::MAGIC_COMMENT_MARKER) } }.map(&:key)
    end
  end
end
