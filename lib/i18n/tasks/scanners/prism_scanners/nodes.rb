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

      if VIEWS_ROOT.match?(file_path)
        true
      elsif COMPONENTS_ROOT.match?(file_path)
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

    # Everything up to and including the last `app/views/`, e.g. the folder of an engine: as in Rails, where each
    # engine adds its own `app/views` to the view paths, the key comes from the path under it.
    VIEWS_ROOT = %r{\A(?:.*/)?app/views/}
    COMPONENTS_ROOT = %r{\A(?:.*/)?app/components/}

    # @param relative [Boolean] for relative keys: modules count with their whole name, e.g. `module Decidim::Admin`.
    def path(relative: false)
      if rails_view?
        folder_path = if VIEWS_ROOT.match?(file_path)
          file_path.sub(VIEWS_ROOT, "").split("/")
        else
          file_path.sub(COMPONENTS_ROOT, "").split("/")
        end

        name = folder_path.pop.split(".").first
        # Remove leading underscores from partials
        name = name[1..] if name.start_with?("_")
        # A ViewComponent sidecar template, app/components/blog/card_component/card_component.html.erb, uses the
        # scope of its component, blog.card_component.
        folder_path.pop if folder_path.last == name && !VIEWS_ROOT.match?(file_path)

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
    attr_reader(:node, :key, :receiver, :options, :parent, :default_arg)

    # @param raw_key [String, nil] the key as written in the source, if it differs from key.
    # @param default_arg [String, Hash, nil] the literal `default:` text, from {Arguments.default_text}.
    def initialize(node:, key:, receiver:, options:, parent:, candidate_keys: nil, raw_key: nil, default_arg: nil)
      @node = node
      @key = key
      @raw_key = raw_key
      @receiver = receiver
      @options = options
      @parent = parent
      @candidate_keys = candidate_keys || []
      @default_arg = default_arg
    end

    def relative_key?
      @key.is_a?(String) && @key.start_with?(".") && @receiver.nil?
    end

    def with_parent(parent)
      copy(parent:)
    end

    def with_node(node)
      copy(node:)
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
        candidate_keys: keys
      )

      [keys.first, occurrence]
    rescue ScopeError
      nil
    end

    # The keys this call may use, most specific first. Empty if the key cannot be resolved.
    def full_keys
      return [] unless key.is_a?(String)
      return [] if relative_key? && !support_relative_keys?

      if relative_key? && support_candidate_keys?
        # In a controller action, Rails looks a relative key up in the action, then in the controller, e.g.
        # ["events.create.success", "events.success"] for `t(".success")` in EventsController#create.
        paths = [parent.path(relative: true)]
        paths << parent.parent.path(relative: true) if parent.is_a?(ParsedMethod)
        paths.map { |path| join_key(scope, path, key[1..]) }
      elsif relative_key?
        [join_key(scope, parent.path(relative: true), key[1..])]
      else
        [key.delete_prefix("."), *@candidate_keys].map { |candidate| join_key(scope, candidate) }
      end
    end

    private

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

    def support_relative_keys?
      parent.support_relative_keys?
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

    def path(relative: false)
      (@parent&.path(relative:) || []) + [relative ? full_path_name : path_name]
    end

    def path_name
      @node.name.to_s.underscore
    end

    # e.g. ["decidim", "admin"] for `module Decidim::Admin`, as Rails's `controller_path` has it.
    def full_path_name
      @node.constant_path.full_name_parts.map { |part| part.to_s.underscore }
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
      path_name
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

    def path(relative: false)
      (@parent&.path(relative:) || []) + [path_name]
    end

    def controller?
      @rails && @node.name.to_s.end_with?("Controller")
    end

    def mailer?
      @rails && @node.name.to_s.end_with?("Mailer")
    end

    def view_component?
      @rails && file_path.present? && COMPONENTS_ROOT.match?(file_path)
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

    # ViewComponent resolves relative keys in any method, private ones too.
    def support_relative_keys?
      (!private? || view_component_method?) && @parent&.support_relative_keys?
    end

    delegate(:support_candidate_keys?, to: :parent)

    def path(relative: false)
      if view_component_method?
        @parent.path(relative:)
      else
        (@parent&.path(relative:) || []) + [@node.name]
      end
    end

    def view_component_method?
      @parent.respond_to?(:view_component?) && @parent.view_component?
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

    def path(relative: false)
      @parent&.path(relative:) || []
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
      return nil if actions.any? { |action| Arguments.dynamic?(action) }

      actions.map(&:to_s)
    end
  end
end
