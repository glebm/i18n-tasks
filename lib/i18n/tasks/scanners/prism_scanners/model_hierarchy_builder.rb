# frozen_string_literal: true

require "i18n/tasks/scanners/prism_scanners/model_hierarchy"
require "prism"
require "set"

module I18n::Tasks::Scanners::PrismScanners
  # Collects the classes of the files that the scan parses, and parses the other files when the hierarchy is first needed.
  class ModelHierarchyBuilder
    def initialize(file_finder:, file_reader:)
      @file_finder = file_finder
      @file_reader = file_reader
      @hierarchy = ModelHierarchy.new
      @added = Set.new
      @complete = false
    end

    def complete?
      @complete
    end

    # @yieldreturn [Prism::Node] the AST of the file
    def add(path, source)
      return if @complete || !path.end_with?(".rb") || !@added.add?(path)

      @hierarchy.add_ast(yield) if (source.valid_encoding? ? source : source.b).match?(/\bclass\b/)
    end

    def hierarchy
      unless @complete
        @file_finder.find_files.each do |path|
          source = @file_reader.read_file(path)
          add(path, source) { Prism.parse(source).value }
        end
        @complete = true
      end
      @hierarchy
    end
  end
end
