# frozen_string_literal: true

require "i18n/tasks/scanners/prism_scanners/model_hierarchy"
require "prism"
require "set"

module I18n::Tasks::Scanners::PrismScanners
  # Builds the {ModelHierarchy} of all Ruby files in the search paths. Takes the classes of a file from the scan if that
  # has parsed it, and parses only the other files, when the hierarchy is first needed.
  class ModelHierarchyBuilder
    # @param file_finder [Files::FileFinder] finds the Ruby files
    # @param file_reader [Files::FileReader]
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

    # @return [ModelHierarchy]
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
