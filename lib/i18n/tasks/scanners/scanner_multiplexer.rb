# frozen_string_literal: true

require "i18n/tasks/scanners/scanner"

module I18n::Tasks::Scanners
  # Run multiple {Scanner Scanners} and merge their results.
  class ScannerMultiplexer < Scanner
    # @param scanners [Array<Scanner>]
    def initialize(scanners:)
      super()
      @scanners = scanners
    end

    # Collect the results of all the scanners. Occurrences of a key from multiple scanners are merged.
    #
    # @return (see Scanner#keys)
    def keys
      results = @scanners.map(&:keys)
      Results::KeyOccurrences.merge_keys results.flatten(1)
    end

    # The relative keys that the scanners skipped in {#keys}, without those that an `i18n-tasks-use` comment names. The
    # comment may be in another file: the key of a helper is often named in the views that use the helper.
    #
    # @return [Array<RubyScanner::UnresolvedKey>]
    def unresolved_relative_keys
      scanners = @scanners.grep(RubyScanner)
      comment_keys = scanners.flat_map(&:comment_keys)
      scanners.flat_map(&:unresolved_relative_keys).uniq.reject do |unresolved|
        comment_keys.any? { |key| key.end_with?(unresolved.key) }
      end
    end
  end
end
