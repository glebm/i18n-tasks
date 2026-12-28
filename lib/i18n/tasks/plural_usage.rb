# frozen_string_literal: true

module I18n::Tasks
  # Decides which plural groups `missing` may skip because the source never uses them with `count:`, e.g. a
  # `sizes: {one: "Small", two: "Large"}` lookup table read as `t("sizes")` or `t("sizes.one")`.
  #
  # A group is skipped only when all of these hold:
  # - It lacks plural forms in the base locale too, so a call with `count:` would likely already miss a form in the
  #   base locale (the Pluralization backend of rails-i18n may still find `other`). A group that is complete in the
  #   base locale but lacks forms in another one, the usual translation gap, is always reported.
  # - The Prism scanner finds the group, or its forms (`sizes.one`), used by literal keys, and none of these uses
  #   passes `count:` or may pass it (`**opts`, magic comments, literal keys found by other scanners).
  # - No call may look it up with `count:` another way: a `default: :sizes` fallback, `helpers.t("sizes", count: n)`,
  #   or a dynamic key with some static text that may be it, e.g. `t("#{kind}_sizes", count: n)`.
  #
  # A dynamic key with no static text, e.g. `t(key, count: n)`, is not taken into account: it may be any key, so
  # it would turn the check off for every group, and the first rule mostly covers it. Nor are calls that the scanners
  # cannot read: a relative key in a helper, a dynamic `scope:`, or, in HAML or Slim, anything but a literal key.
  class PluralUsage
    # @param candidates [Set<String>] the plural groups that lack forms in the base locale
    # @param used [Data::Tree::Siblings] the used key tree (strict, with the keys in the source)
    # @param lookups [Array<KeyLookup>] of each locale, to find the groups that are used through references
    # @param hints [Array<Scanners::Results::KeyOccurrences>] see {Scanners::Results::Occurrence#hint}
    # @param replace_key_exp [#call] replaces the interpolations of a dynamic key, e.g. UsedKeys#replace_key_exp
    # @param log [#call, nil] called with a message for each group that a dynamic key keeps in the report
    def initialize(candidates:, used:, lookups:, hints:, replace_key_exp:, log: nil)
      @candidates = candidates
      @replace_key_exp = replace_key_exp
      @log = log
      @uses = Hash.new { |hash, key| hash[key] = [] }
      @dynamic = []
      @lookups = lookups.select(&:references?)
      index_used(used)
      index_hints(hints)
      @dynamic_re = Regexp.union(@dynamic.map(&:first)) unless @dynamic.empty?
    end

    # @param key [String] the full key of a plural group, without the locale
    # @return [Boolean] whether its missing plural forms are not reported
    def skip?(key)
      return false unless @candidates.include?(key)

      uses = @uses[key]
      return false if uses.empty? || uses.any? { |occurrence| occurrence.plural != false }
      return true unless @dynamic_re&.match?(key)

      if @log
        @dynamic.each do |pattern, source_key, occurrence|
          next unless pattern.match?(key)

          @log.call "Checks the plural forms of #{key}: #{occurrence.path}:#{occurrence.line_num} " \
                    "may look it up as #{source_key} with count:"
        end
      end
      false
    end

    private

    def index_used(tree)
      tree.nodes do |node|
        occurrences = node.data[:occurrences]
        next if occurrences.blank?

        # The key tree has no root above the keys
        key = node.full_key
        occurrences.each do |occurrence|
          add_use(key, occurrence)
          occurrence.candidate_keys&.each { |candidate| add_use(candidate, occurrence) unless candidate == key }
          index_references(node, occurrence)
        end
      end
    end

    def index_references(node, occurrence)
      return if @lookups.empty?

      path = KeyPath.parse(node.full_key)
      candidates = KeyLookup.candidates(occurrence, path)
      targets = @lookups.flat_map { |lookup| lookup.resolve(candidates).steps.drop(1) }
      targets.uniq.each { |target| add_use(target.to_s, occurrence) }
    end

    def index_hints(hints)
      hints.each do |key_occurrences|
        key = key_occurrences.key
        key_occurrences.occurrences.each do |occurrence|
          if key.include?('#{') || key.end_with?(".")
            add_dynamic(key, occurrence)
          else
            add_use(key, occurrence)
          end
        end
      end
    end

    # A use of a group, or of one of its forms: `sizes` or `sizes.one` for the group `sizes`.
    def add_use(key, occurrence)
      if @candidates.include?(key)
        @uses[key] << occurrence
      else
        parent = key.rpartition(".").first
        @uses[parent] << occurrence if @candidates.include?(parent)
      end
    end

    # Each `#{...}` matches any number of key segments.
    def add_dynamic(key, occurrence)
      placeholder = "\u0000"
      text = @replace_key_exp.call(key, placeholder)
      # A key with no static text may be any key
      return if text.delete(placeholder).delete(".").empty?

      pattern = Regexp.escape(text).gsub(placeholder, ".*")
      pattern += ".*" if key.end_with?(".")
      @dynamic << [/\A#{pattern}\z/, key, occurrence]
    end
  end
end
