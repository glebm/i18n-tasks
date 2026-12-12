# frozen_string_literal: true

# These classes are used in the PrismScanners::Visitor class to store the translations found in the parsed code
# Used in the PrismScanners::Visitor class.
module I18n::Tasks::Scanners::PrismScanners
  class Root
    attr_reader(:calls, :translation_calls, :children, :node, :parent, :rails)

    def initialize(node: nil, parent: nil, file_path: nil, rails: false)
      @calls = []
      @translation_calls = []
      @children = []
      @node = node
      @parent = parent
      @rails = rails
      @file_path = file_path
    end

    def file_path
      @file_path || @parent&.file_path
    end

    def add_child(node)
      @children << node
      node
    end

    def add_call(node)
      @calls << node
    end

    def add_translation_call(translation_call)
      @translation_calls += Array(translation_call)
    end

    def rails_view?
      return false unless rails && file_path.present?

      if file_path.include?("app/views/")
        true
      elsif file_path.include?("app/components/")
        !file_path.end_with?(".rb")
      else
        false
      end
    end

    def support_relative_keys?
      rails_view?
    end

    def support_candidate_keys?
      false
    end

    def path
      if rails_view?
        folder_path = if file_path.include?("app/views/")
          file_path.sub(%r{app/views/}, "").split("/")
        else
          file_path.sub(%r{app/components/}, "").split("/")
        end

        name = folder_path.pop.split(".").first
        # Remove leading underscores from partials
        name = name[1..] if name.start_with?("_")

        [*folder_path, name]
      else
        []
      end
    end

    def process
      (@translation_calls + @children.flat_map(&:process)).flatten
    end

    # Only supported for Rails controllers currently
    def private_method
      false
    end

    def method_private?(_name, defined_private)
      defined_private
    end
  end

  class TranslationCall
    class ScopeError < StandardError; end
    attr_reader(:node, :key, :receiver, :options, :parent)

    def initialize(node:, key:, receiver:, options:, parent:, candidate_keys: nil)
      @node = node
      @key = key
      @receiver = receiver
      @options = options
      @parent = parent
      @candidate_keys = candidate_keys || []
    end

    def relative_key?
      @key&.start_with?(".") && @receiver.nil?
    end

    def with_parent(parent)
      copy(parent:)
    end

    def with_node(node)
      copy(node:)
    end

    def occurrences(file_path)
      occurrence(file_path)
    end

    # Returns either a single key string or an array of candidate key strings for this call.
    def full_key
      return nil if key.nil?
      return nil unless key.is_a?(String)
      return nil if relative_key? && !support_relative_keys?

      base_parts = [scope].compact

      if relative_key? && support_candidate_keys?
        # For relative keys in controllers/methods, generate candidate keys by
        # progressively stripping trailing path segments from the parent path.
        # Example: parent.path = ["events", "create"], key = ".success"
        # yields: ["events.create.success", "events.success"]
        parent_path = parent&.path || []
        rel_key = key[1..] # strip leading dot

        candidates = []
        parent_path_length = parent_path.length
        # Do not generate an unscoped bare key (keep_count = 0). Start from full parent path
        parent_path_length.downto(1) do |keep_count|
          parts = base_parts + parent_path.first(keep_count) + [rel_key]
          candidates << parts.compact.join(".")
        end

        candidates.map { |c| c.gsub("..", ".") }
      elsif relative_key?
        # For relative keys in views, just append to the full path
        [base_parts + parent.path + [key[1..]]].flatten.compact.join(".").gsub("..", ".")
      elsif key.start_with?(".")
        [base_parts + [key[1..]]].flatten.compact.join(".").gsub("..", ".")
      elsif @candidate_keys.present?
        ([key] + @candidate_keys).map do |c|
          [base_parts + [c]].flatten.compact.join(".").gsub("..", ".")
        end
      else
        [base_parts + [key]].flatten.compact.join(".").gsub("..", ".")
      end
    end

    private

    def copy(**changes)
      self.class.new(
        node: @node,
        key: @key,
        receiver: @receiver,
        options: @options,
        parent: @parent,
        candidate_keys: @candidate_keys,
        **changes
      )
    end

    def scope
      return nil if @options.nil?
      return nil unless @options.key?("scope")

      scope_value = @options["scope"]
      scope_array = Array(scope_value)

      # ArgumentsVisitor returns a Prism::LocalVariableReadNode for local variables.
      # Scope cannot be resolved if array is empty
      if scope_value.is_a?(Prism::LocalVariableReadNode) ||
          scope_array.empty? ||
          !scope_array.all? { |s| s.is_a?(String) || s.is_a?(Symbol) }
        fail(ScopeError, "Could not process scope")
      end

      scope_array.join(".")
    end

    def occurrence(file_path)
      location = @node.location

      final = full_key
      return nil if final.nil?

      # A zero-length copy slices only the first line, not every line the node spans.
      line = location.copy(length: 0).slice_lines.chomp

      occurrence = ::I18n::Tasks::Scanners::Results::Occurrence.new(
        path: file_path,
        line: line,
        pos: location.start_character_offset,
        # start_character_column counts the characters from the start of the file, twice.
        line_pos: line.byteslice(0, location.start_column).length,
        line_num: location.start_line,
        raw_key: key,
        candidate_keys: Array(final)
      )

      # full_key may be a single String or an Array of candidate strings
      if final.is_a?(Array)
        [final.first, occurrence]
      else
        [final, occurrence]
      end
    rescue ScopeError
      nil
    end

    # Only public methods are added to the context path
    # Only some classes supports relative keys
    def support_relative_keys?
      (parent.is_a?(ParsedMethod) || parent.is_a?(Root)) && parent.support_relative_keys?
    end

    # Not supported for Rails views
    def support_candidate_keys?
      support_relative_keys? && parent.support_candidate_keys?
    end
  end

  class ParsedModule < Root
    def support_relative_keys?
      false
    end

    def path
      (@parent&.path || []) + [path_name]
    end

    def path_name
      @node.name.to_s.underscore
    end
  end

  class ParsedClass < Root
    attr_reader(:private_method)

    def initialize(node:, parent:, rails:)
      @private_method = false
      @explicit_visibility = {}
      @methods = []
      @before_actions = []

      super
    end

    def add_child(node)
      case node
      when ParsedMethod
        @methods << node
      when ParsedBeforeAction
        @before_actions << node
      end

      super
    end

    # `private` / `protected` / `public` without arguments: applies to the methods defined after it.
    def default_visibility!(private_method)
      @private_method = private_method
    end

    # `private :name` or `private def name`: applies to that method only, wherever it is defined.
    def method_visibility!(name, private_method)
      @explicit_visibility[name.to_sym] = private_method
    end

    def method_private?(name, defined_private)
      @explicit_visibility.fetch(name.to_sym, defined_private)
    end

    def process
      if controller?
        process_controller
      else
        super
      end
    end

    def process_controller # rubocop:disable Metrics/AbcSize,Metrics/CyclomaticComplexity,Metrics/MethodLength,Metrics/PerceivedComplexity
      methods_by_name = @methods.group_by(&:name)
      actions = @methods.reject(&:private?)

      # For each before_action we need to
      # - Find which method it calls
      # - Find out which methods it applies to
      # - Calculate translation calls (and see if they are relative)
      # - Add the translation calls to the methods it applies to

      @before_actions.each do |before_action|
        before_action_name = before_action.name&.to_sym
        method_call = methods_by_name[before_action_name]&.first
        translation_calls = (method_call&.translation_calls || []) + before_action.translation_calls

        # We need to handle the parent here, should not be the before_action when it is called in the method.
        actions.each do |method|
          next unless before_action.applies_to?(method.name)

          method.add_translation_call(
            translation_calls.map do |call|
              call.with_parent(method)
            end
          )
        end
      end

      nested_calls = {}
      new_translation_calls = []

      actions.each do |method|
        method.calls.each do |call|
          next if call.receiver.present?

          other_method = methods_by_name[call.name]&.first
          next unless other_method

          nested_calls[method.name] ||= []
          nested_calls[method.name] << other_method.name

          if nested_calls[call.name]&.include?(method.name)
            next
          end

          other_method.translation_calls.each do |translation_call|
            new_translation_calls.push(translation_call.with_parent(method))
          end
        end
      end

      @translation_calls + @children.flat_map(&:process) + new_translation_calls
    end

    def support_relative_keys?
      controller? || mailer? || view_component?
    end

    def support_candidate_keys?
      controller?
    end

    def path
      (@parent&.path || []) + [path_name]
    end

    def controller?
      @rails && @node.name.to_s.end_with?("Controller")
    end

    def mailer?
      @rails && @node.name.to_s.end_with?("Mailer")
    end

    def view_component?
      @rails && file_path.present? && file_path.include?("app/components/")
    end

    def path_name
      path = @node.constant_path.full_name_parts.map { |s| s.to_s.underscore }
      path.last.delete_suffix!("_controller") if controller?

      path
    end
  end

  class ParsedMethod < Root
    def initialize(node:, parent:, private_method: false)
      @private_method = private_method

      super(node: node, parent: parent)
    end

    def private?
      @parent.method_private?(name, @private_method)
    end

    def support_relative_keys?
      !private? && @parent&.support_relative_keys?
    end

    delegate(:support_candidate_keys?, to: :parent)

    def path
      if @parent.respond_to?(:view_component?) && @parent.view_component?
        @parent.path
      else
        (@parent&.path || []) + [@node.name]
      end
    end

    def name
      @node.name
    end

    def process
      @translation_calls
    end
  end

  class ParsedBeforeAction < Root
    attr_accessor(:name)
    attr_reader(:only, :except)

    def initialize(node:, parent:, name: nil, only: nil, except: nil)
      @name = name
      self.only = only
      self.except = except

      super(node: node, parent: parent)
    end

    def only=(actions)
      @only = action_names(actions)
    end

    def except=(actions)
      @except = action_names(actions)
    end

    def support_relative_keys?
      false
    end

    def applies_to?(method_name)
      name = method_name.to_s
      (@only.nil? || @only.include?(name)) && (@except.nil? || !@except.include?(name))
    end

    def path
      @parent&.path || []
    end

    def process
      @translation_calls.filter { |call| !call.relative_key? }
    end

    private

    # A list that cannot be read statically, such as a constant or a list with a
    # method call in it, does not limit the actions the before_action applies to.
    # An empty list is kept, so `only: []` applies to no action.
    def action_names(actions)
      return nil if actions.nil?

      actions = Array(actions)
      return nil if actions.any? { |action| action.nil? || action.is_a?(Prism::Node) }

      actions.map(&:to_s)
    end
  end
end
