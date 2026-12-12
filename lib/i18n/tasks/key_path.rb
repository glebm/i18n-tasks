# frozen_string_literal: true

require "i18n/tasks/split_key"

module I18n
  module Tasks
    # An immutable path to a node in a translation tree, as an array of key segments.
    #
    # Unlike a dotted String, a KeyPath keeps segments that contain a dot (e.g. `{"en" => {"a.b" => "x"}}`)
    # distinct from nested keys. Parse a dotted String only at the edges (user input, config, source scanners)
    # and use {#to_s} only for display and pattern matching.
    #
    #   path = KeyPath.parse("en.users.title") # => KeyPath["en", "users", "title"]
    #   path.parent                            # => KeyPath["en", "users"]
    #   path.child("x")                        # => KeyPath["en", "users", "title", "x"]
    #   KeyPath["en", "a.b"].to_s              # => "en.a.b" (lossy: display only)
    class KeyPath
      include Comparable

      attr_reader :segments, :hash
      alias_method :to_a, :segments

      class << self
        # @param key [String, Symbol, KeyPath] a dotted key, split with {SplitKey.split_key}.
        # @return [KeyPath]
        def parse(key)
          return key if key.is_a?(KeyPath)

          trusted(SplitKey.split_key(key.to_s).map! { |s| -s })
        end

        # @param segments [Array<String, Symbol>] used verbatim: segments may contain dots.
        def [](*segments)
          new(segments)
        end

        # Builds a KeyPath from segments that are already frozen Strings, skipping coercion.
        # Used by the tree internals on the hot path.
        # @api private
        def trusted(segments)
          obj = allocate
          obj.send(:init, segments.frozen? ? segments : segments.freeze)
          obj
        end
      end

      # @param segments [Array<String, Symbol>]
      def initialize(segments)
        init(segments.map { |s| (s.instance_of?(String) && s.frozen?) ? s : -s.to_s }.freeze)
      end

      def size
        @segments.size
      end
      alias_method :length, :size

      def empty?
        @segments.empty?
      end

      def first
        @segments.first
      end

      def last
        @segments.last
      end

      # @return [String, KeyPath, nil] a segment for an Integer, a KeyPath for a Range or (start, length).
      def [](*args)
        result = @segments[*args]
        result.is_a?(Array) ? self.class.trusted(result) : result
      end

      # @return [KeyPath, nil] nil for the empty path.
      def parent
        return nil if empty?

        self.class.trusted(@segments[0..-2])
      end

      # @param segment [String, Symbol] a single segment, used verbatim (it may contain dots).
      def child(segment)
        segment = -segment.to_s unless segment.instance_of?(String) && segment.frozen?
        self.class.trusted(@segments.dup.push(segment))
      end

      # @param other [KeyPath, Array<String>] appended segment-wise. Strings are not accepted: parse them first.
      def +(other)
        other_segments = other.is_a?(KeyPath) ? other.segments : KeyPath.new(other).segments
        return self if other_segments.empty?
        return other if empty? && other.is_a?(KeyPath)

        self.class.trusted(@segments + other_segments)
      end

      # @return [KeyPath] without the first `n` segments, e.g. to drop the locale.
      def drop(count)
        return self if count.zero?

        self.class.trusted(@segments.drop(count))
      end

      # Segment-wise prefix check: KeyPath["a", "bc"] does not start with KeyPath["a", "b"].
      def start_with?(other)
        other = KeyPath.parse(other) unless other.is_a?(KeyPath)
        other.size <= size && @segments.first(other.size) == other.segments
      end

      # Proper ancestors, nearest first, excluding the empty path.
      #   KeyPath["a", "b", "c"].ancestors # => [KeyPath["a", "b"], KeyPath["a"]]
      # @return [Enumerator<KeyPath>] if no block given
      def ancestors
        return enum_for(:ancestors) { [size - 1, 0].max } unless block_given?

        (size - 1).downto(1) { |n| yield self.class.trusted(@segments.first(n)) }
        self
      end

      # Dotted String for display and key pattern matching. Lossy if a segment contains a dot.
      def to_s
        @segments.join(".")
      end

      def to_key_path
        self
      end

      def inspect
        "#{self.class.name.split("::").last}#{@segments.inspect}"
      end

      def ==(other)
        other.is_a?(KeyPath) && other.hash == @hash && other.segments == @segments
      end
      alias_method :eql?, :==

      def <=>(other)
        @segments <=> other.segments if other.is_a?(KeyPath)
      end

      private

      def init(segments)
        @segments = segments
        @hash = segments.hash
        freeze
      end

      public

      EMPTY = trusted([].freeze)
    end
  end
end
