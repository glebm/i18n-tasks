# frozen_string_literal: true

require "set"
require "i18n/tasks/key_path"

module I18n::Tasks
  # Finds the keys that calls in the source read in one locale, as I18n does: the first of the possible keys that has a
  # value, following the references (`link: :target`) on the way, also in the middle of a key (`link.title`).
  #
  # Reads the stored key trees without copying them. The keys stay as they are written in the source, because each
  # locale may have other references.
  class KeyLookup
    # What a lookup came to.
    #
    # @!attribute steps [Array<KeyPath>] the keys read in the locale's own data: each reference, then the key with the
    #   value, if it has one. Not the keys in external data.
    # @!attribute found [Boolean] whether there is a value, in the locale's own data or in external data
    # @!attribute target [KeyPath, nil] the key that the last reference leads to, if there is no value there
    # @!attribute ref_info [Array(String, String), nil] the parts of the key in the source and of `target` that differ:
    #   `link` and `section`, when `link.title` leads to `section.title`
    # @!attribute broken [Boolean] whether the references lead to no key: they go in a circle, or one is empty
    Result = Struct.new(:steps, :found, :target, :ref_info, :broken)

    NOT_FOUND = Result.new([].freeze, false).freeze
    private_constant :NOT_FOUND

    # How many references to follow for one key. They go in a circle if there are more.
    MAX_REFERENCES = 50
    private_constant :MAX_REFERENCES

    # @param stored [Data::Tree::Siblings, nil] the locale's own keys, without the locale root
    # @param external [Data::Tree::Siblings, nil] its keys in external data (`data.external`)
    def initialize(stored:, external: nil)
      @stored = stored
      @external = external
    end

    # @param occurrence [Scanners::Results::Occurrence]
    # @param path [KeyPath] the key that the occurrence is under in the used key tree
    # @return [Array<KeyPath>] the keys that the call may read, in order. Only `path` if the scanner lists none, as in
    #   Slim and Haml files.
    def self.candidates(occurrence, path)
      keys = occurrence.candidate_keys
      return keys.map { |key| KeyPath.parse(key) } if keys.present?

      # Split on its dots again as I18n does: a used key's path may end in a blank segment (`t(".title..")`)
      [path.segments.include?("") ? KeyPath.parse(path.to_s) : path]
    end

    # @param candidates [Array<KeyPath>]
    # @return [Result] of the first candidate with a value. If none has one, of the first that is, or is below, a
    #   reference.
    def resolve(candidates)
      unresolved = nil
      candidates.each do |path|
        result = lookup(path)
        return result if result.found

        unresolved ||= result unless result.steps.empty?
      end
      unresolved || NOT_FOUND
    end

    # @param path [KeyPath]
    # @return [Boolean] whether the locale has the key, without following references: the value of a reference counts
    def key?(path)
      value?(@stored&.dig(*path)) || !@external&.dig(*path).nil?
    end

    # @param path [KeyPath]
    # @return [Boolean] whether the key is below a reference (`link.title`, with `link: :target`)
    def below_reference?(path)
      size = reference_size(@stored, path)
      !size.nil? && size < path.size
    end

    # @return [Boolean] whether the locale's own data has any references
    def references?
      return @has_references if defined?(@has_references)

      @has_references = @stored.present? && @stored.nodes.any?(&:reference?)
    end

    # @param path [KeyPath] a key in the locale's own data
    # @return [Array<KeyPath>] the references in the section at `path`
    def references_under(path)
      section = @stored&.dig(*path)&.children
      return [] unless section

      section.key_paths(prefix: path).filter_map { |key_path, node| key_path if node.reference? }
    end

    private

    def lookup(source_path)
      path = source_path
      steps = []
      rest = path.size
      MAX_REFERENCES.times do
        node = @stored&.dig(*path)
        return Result.new(steps << path, true) if value?(node) && !node.reference?

        nodes, size = reference_on_the_way(path)
        unless size
          return Result.new(steps, true) if @external&.dig(*path)
          return NOT_FOUND if path.equal?(source_path)

          return Result.new(steps, false, path, [source_path, path].map { |key| first(key, key.size - rest).to_s })
        end

        reference = first(path, size)
        steps << reference if nodes.equal?(@stored)
        rest = [rest, path.size - size].min
        target = KeyPath.parse(nodes.dig(*reference).value.to_s)
        break if target.size.zero?

        path = KeyPath.trusted(target.segments + path.segments.drop(size))
      end
      Result.new(steps, false, nil, nil, true)
    end

    def first(path, size)
      KeyPath.trusted(path.segments.first(size))
    end

    # @return [Array(Data::Tree::Siblings, Integer), nil] the keys with the first reference that `path` is or is below,
    #   and how many segments of `path` lead to it
    def reference_on_the_way(path)
      [@stored, @external].each do |nodes|
        size = reference_size(nodes, path)
        return [nodes, size] if size
      end
      nil
    end

    # @return [Integer, nil] how many segments of `path` lead to a reference, or nil if none is on the way
    def reference_size(nodes, path)
      path.segments.each_with_index do |segment, i|
        node = nodes&.key_to_node&.[](segment)
        return nil unless node
        return i + 1 if node.reference?

        nodes = node.children
      end
      nil
    end

    def value?(node)
      !node.nil? && (!node.children.nil? || !node.value.nil?)
    end
  end
end
