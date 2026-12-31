# frozen_string_literal: true

# These classes are used in the PrismScanners::Visitor class to store the translations found in the parsed code
# Used in the PrismScanners::Visitor class.
require_relative "../extensions/context"

module I18n::Tasks::Scanners::PrismScanners
  class Root
    attr_reader(:calls, :translation_calls, :children, :node, :parent)

    NO_EXTENSIONS = [].freeze

    # @param scopes_extensions [Array<Extensions::Extension>] the extensions that resolve relative keys, set on
    #   the root only.
    def initialize(node: nil, parent: nil, file_path: nil, rails: false, scopes_extensions: nil)
      @scopes_extensions = scopes_extensions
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

    def rails
      @rails || @parent&.rails || false
    end

    def add_child(node)
      @children << node
      node
    end

    def add_call(node)
      @calls << node
    end

    # @param offset [Integer] in the parsed code
    # @return [Root] the innermost class, module, method or before_action around the offset, or this node.
    def enclosing(offset)
      # The last one: a method in a module in a class is a child of the class, after the module
      child = @children.reverse_each.find { |c| (c.node.location.start_offset...c.node.location.end_offset).cover?(offset) }
      child ? child.enclosing(offset) : self
    end

    # The names of the methods called here without a receiver.
    def called_names
      @calls.reject(&:receiver).map(&:name)
    end

    def add_translation_call(translation_call)
      @translation_calls += Array(translation_call)
    end

    # The node that a relative key used here is resolved for: the file, or the class or method around the call.
    # @return [Array<Array<String>>, nil] the scopes from the first extension that applies, or nil.
    #   Read once per node, after the file is scanned.
    def relative_scopes
      return @relative_scopes if defined?(@relative_scopes)

      @relative_scopes = find_relative_scopes
    end

    # @return [Boolean] whether a relative key used here cannot be resolved. Not if an extension from the config returned
    #   an empty list, which says that the key is not used.
    def relative_scopes_unknown?
      relative_scopes.blank? && (@relative_scopes_from.nil? ||
        I18n::Tasks::Scanners::Extensions::RailsExtensions::ALL.include?(@relative_scopes_from.class))
    end

    # @return [Array<Extensions::Extension>]
    def scopes_extensions
      @scopes_extensions || @parent&.scopes_extensions || NO_EXTENSIONS
    end

    # The parts of the names of the classes and modules this node is in, for model keys.
    def path
      []
    end

    def constant_name
      nil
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

    private

    # The name as written, e.g. "Admin::Users" for `class Admin::Users`. Only the last name when the path has
    # dynamic parts, e.g. "Error" for `class self::Error`.
    def own_constant_name
      @node.constant_path.full_name.delete_prefix("::")
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
      @node.name.to_s
    end

    def find_relative_scopes
      scopes = scopes_extensions
      return nil if scopes.empty?

      context = I18n::Tasks::Scanners::Extensions::Context.new(node: self)
      scopes.each do |extension|
        result = extension.scopes(context)
        next if result.nil?

        @relative_scopes_from = extension
        return check_scopes(extension, result)
      end
      nil
    end

    def check_scopes(extension, result)
      valid = result.is_a?(Array) && result.all? do |scope|
        scope.is_a?(Array) && scope.all? { |part| part.is_a?(String) || part.is_a?(Symbol) }
      end
      return result if valid

      fail ArgumentError, "#{extension.class.name}#scopes must return nil or an Array of key parts lists, " \
                          "e.g. [[\"users\", \"show\"]], got #{result.inspect}"
    end
  end

  class TranslationCall
    class ScopeError < StandardError; end
    attr_reader(:node, :key, :receiver, :options, :parent, :default_arg, :comment)

    # Calls that look up `.subject` without naming it. `mail` is also the getter of the message, e.g. `mail.from`.
    SUBJECT_CALLS = %i[mail default_i18n_subject].freeze

    # @param raw_key [String, nil] the key as written in the source, if it differs from key.
    # @param default_arg [String, Hash, nil] the literal `default:` text, from {Arguments.default_text}.
    # @param plural [Boolean, nil] whether the call passes `count:`, or nil if that is unknown.
    # @param hint [Boolean] whether the call only may look the key up with `count:`. See Results::Occurrence#hint.
    # @param comment [Boolean] whether the call is in an `i18n-tasks-use` comment.
    def initialize(node:, key:, receiver:, options:, parent:, candidate_keys: nil, raw_key: nil, default_arg: nil, # rubocop:disable Metrics/ParameterLists
      plural: nil, hint: false, comment: false)
      @node = node
      @key = key
      @raw_key = raw_key
      @receiver = receiver
      @options = options
      @parent = parent
      @candidate_keys = candidate_keys || []
      @default_arg = default_arg
      @plural = plural
      @hint = hint
      @comment = comment
    end

    def relative_key?
      @key.is_a?(String) && @key.start_with?(".") && @receiver.nil?
    end

    # @return [Boolean] whether the call uses a relative key that no extension resolves. Not for dynamic keys, which
    #   are kept only with `search.strict: false`, nor for the subject that `mail` looks up without naming it.
    def unresolved_relative_key?
      relative_key? && !@hint && !@key.include?("\#{") && !implicit_subject? && @parent.relative_scopes_unknown?
    end

    def with_parent(parent)
      copy(parent:)
    end

    # For a call in an `i18n-tasks-use` comment, which does not say whether the code passes `count:`.
    def with_comment_node(node)
      copy(node:, plural: nil, comment: true)
    end

    # @return [Array(String, Results::Occurrence), nil] the key and its occurrence, or nil if the key cannot be resolved
    def occurrence(file_path)
      keys = full_keys
      return nil if keys.empty?

      location = @node.location
      # A zero-length copy slices only the first line, not every line the node spans.
      line = location.copy(length: 0).slice_lines.chomp

      occurrence = ::I18n::Tasks::Scanners::Results::Occurrence.new(
        path: file_path,
        line: line,
        pos: location.start_character_offset,
        # start_character_column counts the characters from the start of the file, twice.
        line_pos: line.byteslice(0, location.start_column).length,
        line_num: location.start_line,
        raw_key: @raw_key || key,
        default_arg: @default_arg,
        candidate_keys: keys,
        plural: @plural,
        hint: @hint
      )

      [keys.first, occurrence]
    rescue ScopeError
      nil
    end

    # The keys this call may use, most specific first. Empty if the key cannot be resolved.
    def full_keys
      return [] unless key.is_a?(String)

      if relative_key?
        # The extensions give the scopes, most specific first, e.g. [["events", "create"], ["events"]] for
        # `t(".success")` in EventsController#create.
        scopes = parent.relative_scopes || []
        scopes.map { |relative_scope| join_key(scope, relative_scope, key[1..]) }
      else
        [key.delete_prefix("."), *@candidate_keys].map { |candidate| join_key(scope, candidate) }
      end
    end

    private

    def implicit_subject?
      @key == ".subject" && !@comment && @node.is_a?(Prism::CallNode) && SUBJECT_CALLS.include?(@node.name)
    end

    def copy(**changes)
      self.class.new(
        node: @node,
        key: @key,
        raw_key: @raw_key,
        receiver: @receiver,
        options: @options,
        parent: @parent,
        candidate_keys: @candidate_keys,
        default_arg: @default_arg,
        plural: @plural,
        hint: @hint,
        comment: @comment,
        **changes
      )
    end

    def scope
      return nil if @options.nil?
      return nil unless @options.key?("scope")

      scope_array = Array(@options["scope"])

      # A scope that cannot be read statically, or an empty one, cannot be resolved.
      if scope_array.empty? || !scope_array.all? { |s| s.is_a?(String) || s.is_a?(Symbol) }
        fail(ScopeError, "Could not process scope")
      end

      scope_array.join(".")
    end

    # Joins key parts, which may be nested arrays or nil, e.g. join_key("scope", ["events", "create"], "title").
    # Dots are only merged where two parts meet, so the source kept in a dynamic part, e.g. `#{rand(1..20)}`,
    # is left as it is.
    def join_key(*parts)
      parts.flatten.compact.map(&:to_s).reject(&:empty?).reduce do |joined, part|
        "#{joined.delete_suffix(".")}.#{part.delete_prefix(".")}"
      end.to_s
    end
  end

  class ParsedModule < Root
    def path
      (@parent&.path || []) + [path_name]
    end

    # The whole name, as Rails has it: ["decidim", "admin"] for `module Decidim::Admin`. A leading `::`, as in
    # `module ::Shop`, adds no part.
    def path_name
      @node.constant_path.full_name_parts.map { |part| part.to_s.underscore }.reject(&:empty?)
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
      @node.name.to_s.underscore
    end

    # e.g. "Admin::Users" for `module Users` in `module Admin`.
    def constant_name
      [@parent&.constant_name, own_constant_name].compact.join("::")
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

    # Adds the translation calls that each action reaches through its before_actions and the methods it calls, with the
    # action as their parent, since Rails resolves relative keys with the name of the running action.
    def process_controller
      methods_by_name = @methods.group_by(&:name).transform_values(&:first)

      reached_calls = @methods.reject(&:private?).flat_map do |action|
        before_actions = @before_actions.select { |before_action| before_action.applies_to?(action.name) }
        reached = before_actions + called_methods([action, *before_actions], methods_by_name) - [action]
        reached.flat_map(&:translation_calls).map { |call| call.with_parent(action) }
      end

      @translation_calls + @children.flat_map(&:process) + reached_calls
    end

    def path
      (@parent&.path || []) + [path_name]
    end

    def controller?
      @rails && @node.name.to_s.end_with?("Controller")
    end

    def mailer?
      @rails && I18n::Tasks::Scanners::Extensions::RailsExtensions::Mailer.mailer?(
        class_name: @node.name.to_s, superclass_name:, file_path:
      )
    end

    def path_name
      path = @node.constant_path.full_name_parts.map { |s| s.to_s.underscore }.reject(&:empty?)
      path.last.delete_suffix!("_controller") if controller?

      path
    end

    # e.g. "Admin::UsersController" for `class UsersController` in `module Admin`.
    def constant_name
      [@parent&.constant_name, own_constant_name].compact.join("::")
    end

    # e.g. ["admin", "users_controller"]: like #path, without dropping "_controller".
    def constant_path_parts
      constant_name.underscore.split("/")
    end

    def superclass_name
      @node.superclass&.slice
    end

    private

    # The methods of this class that the nodes call, directly or through each other, each once.
    def called_methods(nodes, methods_by_name)
      found = Set.new
      pending = nodes
      until pending.empty?
        methods = methods_by_name.values_at(*pending.flat_map(&:called_names)).compact
        pending = methods.select { |method| found.add?(method) }
      end
      found.to_a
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

    def path
      (@parent&.path || []) + [@node.name]
    end

    def name
      @node.name
    end

    def process
      @translation_calls
    end
  end

  class ParsedBeforeAction < Root
    attr_accessor(:names)
    attr_reader(:only, :except)

    def initialize(node:, parent:, names: [], only: nil, except: nil)
      @names = names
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

    # The callbacks themselves and, for a lambda or block, the methods it calls.
    def called_names
      @names.map(&:to_sym) + super
    end

    # Relative keys are resolved in the actions that the before_action applies to.
    def relative_scopes
      nil
    end

    def relative_scopes_unknown?
      true
    end

    def applies_to?(method_name)
      name = method_name.to_s
      (@only.nil? || @only.include?(name)) && (@except.nil? || !@except.include?(name))
    end

    def path
      @parent&.path || []
    end

    def process
      @translation_calls
    end

    private

    # A list that cannot be read statically, such as a constant or a list with a
    # method call in it, does not limit the actions the before_action applies to.
    # An empty list is kept, so `only: []` applies to no action.
    def action_names(actions)
      return nil if actions.nil?

      actions = Array(actions)
      return nil if actions.any? { |action| Arguments.dynamic?(action) }

      actions.map(&:to_s)
    end
  end
end
