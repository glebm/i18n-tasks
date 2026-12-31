# frozen_string_literal: true

require "set"
require "i18n/tasks/key_path"

module I18n::Tasks
  # Finds the key that a call reads in one locale, as I18n does: the first of its possible keys with a value, following
  # references (`link: :target`), also in the middle of a key (`link.title`).
  class KeyLookup
    # @!attribute steps [Array<KeyPath>] each reference, then the key with the value. Without keys in external data.
    # @!attribute target [KeyPath, nil] the key that the last reference leads to, if it has no value
    # @!attribute ref_info [Array(String, String), nil] `link` and `section`, when `link.title` leads to `section.title`
    # @!attribute broken [Boolean] whether the references go in a circle, or one is empty
    Result = Struct.new(:steps, :found, :target, :ref_info, :broken)

    NOT_FOUND = Result.new([].freeze, false).freeze
    private_constant :NOT_FOUND

    # More than this is taken for a circle
    MAX_REFERENCES = 50
    private_constant :MAX_REFERENCES

    def initialize(stored:, external: nil)
      @stored = stored
      @external = external
    end

    # @return [Array<KeyPath>] the keys that the call may read, in order
    def self.candidates(occurrence, path)
      keys = occurrence.candidate_keys
      return keys.map { |key| KeyPath.parse(key) } if keys.present?

      # I18n drops blank segments (`t(".title..")`)
      [path.segments.include?("") ? KeyPath.parse(path.to_s) : path]
    end

    # @return [Result] of the first candidate with a value, or else of the first that goes through a reference
    def resolve(candidates)
      unresolved = nil
      candidates.each do |path|
        result = lookup(path)
        return result if result.found

        unresolved ||= result unless result.steps.empty?
      end
      unresolved || NOT_FOUND
    end

    # Does not follow references: a reference counts as a value.
    def key?(path)
      value?(@stored&.dig(*path)) || !@external&.dig(*path).nil?
    end

    def below_reference?(path)
      size = reference_size(@stored, path)
      !size.nil? && size < path.size
    end

    def references?
      return @has_references if defined?(@has_references)

      @has_references = @stored.present? && @stored.nodes.any?(&:reference?)
    end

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

    def reference_on_the_way(path)
      [@stored, @external].each do |nodes|
        size = reference_size(nodes, path)
        return [nodes, size] if size
      end
      nil
    end

    # @return [Integer, nil] how many segments of `path` lead to the first reference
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
