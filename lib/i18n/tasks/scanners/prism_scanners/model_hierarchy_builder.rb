# frozen_string_literal: true

require "i18n/tasks/scanners/prism_scanners/model_hierarchy"
require "prism"

module I18n::Tasks::Scanners::PrismScanners
  # Builds the {ModelHierarchy} of all Ruby files in the search paths when it is first needed. Takes the classes of a
  # file from the scan if that has parsed it, and parses only the other files.
  class ModelHierarchyBuilder
    # @param file_finder [Files::FileFinder] finds the Ruby files
    # @param file_reader [Files::FileReader]
    def initialize(file_finder:, file_reader:)
      @file_finder = file_finder
      @file_reader = file_reader
      @recordings = {}
      @mutex = Mutex.new
    end

    def built?
      !@hierarchy.nil?
    end

    # Keeps what the hierarchy needs of a parsed file, which is much less than its AST.
    def record(path, source, ast)
      return if built? || @recordings.key?(path)

      @recordings[path] = class?(source) ? Recording.new.tap { |recording| ast.accept(ModelHierarchy::Collector.new(recording)) } : nil
    end

    # @return [ModelHierarchy]
    def hierarchy
      @hierarchy || @mutex.synchronize { @hierarchy ||= build }
    end

    private

    # In the order of the files, not of the scan: the first superclass found for a class counts.
    def build
      hierarchy = ModelHierarchy.new
      @file_finder.find_files.each do |path|
        next @recordings[path]&.replay(hierarchy) if @recordings.key?(path)

        source = @file_reader.read_file(path)
        hierarchy.add_ast(Prism.parse(source).value) if class?(source)
      end
      @recordings = {}
      hierarchy
    end

    def class?(source)
      (source.valid_encoding? ? source : source.b).match?(/\bclass\b/)
    end

    # The calls that {ModelHierarchy::Collector} makes on a hierarchy, to repeat them on another one.
    class Recording
      def initialize
        @calls = []
      end

      ModelHierarchy::COLLECTED.each do |name|
        define_method(name) { |*args, **options| @calls << [name, args, options] }
      end

      def replay(hierarchy)
        @calls.each { |name, args, options| hierarchy.public_send(name, *args, **options) }
      end
    end
    private_constant :Recording
  end
end
