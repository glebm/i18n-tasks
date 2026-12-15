# frozen_string_literal: true

require "i18n/tasks/split_key"

module I18n
  module Tasks
    # An immutable path to a node in a key tree, as an array of key segments.
    #
    # Unlike a dotted String, a KeyPath keeps a segment that contains a dot (`{"a.b" => "x"}`) apart from nested
    # keys (`{"a" => {"b" => "x"}}`), and a blank segment (`{"nested" => {"" => "x"}}`) apart from its parent.
    # Parse a dotted String only at the edges (user input, config, source scanners), and use {#to_s} only for
    # display and key pattern matching.
    #
    # Build paths while walking a tree (e.g. {Data::Tree::Traversal#key_paths}). Do not keep them on the nodes:
    # a path on every stored node costs too much memory.
    #
    #   path = KeyPath.parse("users.title") # => KeyPath["users", "title"]
    #   path.parent                         # => KeyPath["users"]
    #   path.child("a.b")                   # => KeyPath["users", "title", "a.b"]
    #   path.child("a.b").to_s              # => "users.title.a.b" (lossy: display only)
    #   tree.dig(*path)                     # the node at the path, segment by segment
    class KeyPath
      include Comparable

      attr_reader :segments
      alias_method :to_a, :segments

      class << self
        # @param key [String, Symbol, KeyPath] a dotted key, split with {SplitKey.split_key}.
        # @return [KeyPath]
        def parse(key)
          return key if key.is_a?(KeyPath)

          trusted(SplitKey.split_key(key.to_s).map! { |segment| -segment })
        end

        # Like {.parse}, but keeps a blank last segment: the inverse of the `keys` output format
        # (`Traversal#key_names`), where `en.nested.` is the blank key under `en.nested` and `en.` the blank key
        # under `en`. {.parse} drops the trailing dot, which turns such a key into its parent.
        # @param key [String] a dotted key
        # @return [KeyPath]
        def parse_key_name(key)
          path = parse(key)
          key.end_with?(".") ? path.child("") : path
        end

        # @param segments [Array<String, Symbol, nil>] used verbatim: a segment may be blank or contain dots.
        def [](*segments)
          new(segments)
        end

        # @param segments [Array<String, nil>] frozen Strings (or nil, for a null key), not checked.
        # @api private
        def trusted(segments)
          obj = allocate
          obj.send(:init, segments.frozen? ? segments : segments.freeze)
          obj
        end

        # @return [String, nil] a frozen String, or nil for a null key (`~:` in YAML).
        def segment(key)
          (key.nil? || (key.instance_of?(String) && key.frozen?)) ? key : -key.to_s
        end
      end

      # @param segments [Array<String, Symbol, nil>]
      def initialize(segments)
        init(segments.map { |segment| self.class.segment(segment) }.freeze)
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

      # @return [KeyPath, nil] nil for the empty path.
      def parent
        return nil if empty?

        self.class.trusted(@segments[0..-2])
      end

      # @param segment [String, Symbol, nil] a single segment, used verbatim: it may be blank or contain dots.
      def child(segment)
        self.class.trusted(@segments.dup.push(self.class.segment(segment)))
      end

      # @return [KeyPath] without the first `count` segments.
      def drop(count)
        return self if count.zero?

        self.class.trusted(@segments.drop(count))
      end

      # Proper ancestors, nearest first, excluding the empty path.
      #   KeyPath["a", "b", "c"].ancestors.to_a # => [KeyPath["a", "b"], KeyPath["a"]]
      def ancestors
        return enum_for(:ancestors) { [size - 1, 0].max } unless block_given?

        (size - 1).downto(1) { |count| yield self.class.trusted(@segments.first(count)) }
        self
      end

      # The dotted key, for display and key pattern matching. Lossy if a segment is blank or contains a dot.
      def to_s
        @segments.join(".")
      end

      def inspect
        "KeyPath#{@segments.inspect}"
      end

      # Not memoized: most paths are made while walking a tree and never hashed.
      def hash
        @segments.hash
      end

      def ==(other)
        other.is_a?(KeyPath) && other.segments == @segments
      end
      alias_method :eql?, :==

      def <=>(other)
        @segments.map(&:to_s) <=> other.segments.map(&:to_s) if other.is_a?(KeyPath)
      end

      private

      def init(segments)
        @segments = segments
        freeze
      end

      public

      EMPTY = trusted([].freeze)
    end
  end
end
