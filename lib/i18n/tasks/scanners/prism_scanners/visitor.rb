# frozen_string_literal: true

require "prism/visitor"
require_relative "nodes"
require_relative "arguments"
require_relative "model_hierarchy"

# Implementation of Prism::Visitor (https://ruby.github.io/prism/rb/Prism/Visitor.html)
# It processes the parsed AST from Prism and creates a new AST with the nodes defined in prism_scanners/nodes.rb
# It defines processing of arguments in a way that is needed for the translation calls.
# The argument `rails` is used to determine if the scanner should handle Rails specific calls, such as
# `before_action`, `human_attribute_name`, and `model_name.human`.

module I18n::Tasks::Scanners::PrismScanners
  class Visitor < Prism::Visitor # rubocop:disable Metrics/ClassLength
    MAGIC_COMMENT_PREFIX = /\A.\s*i18n-tasks-use\s+/

    attr_reader(:calls, :current_module, :current_class, :current_method, :root, :processed_magic_comment_ids)

    def initialize(rails: false, file_path: nil, model_hierarchy: nil)
      @calls = []

      @current_module = nil
      @current_class = nil
      @current_method = nil
      @root = Root.new(file_path:, rails: rails)
      @processed_magic_comment_ids = []

      @rails = rails
      @model_hierarchy = model_hierarchy
      @lexical_scopes = []

      # Needs to have () because the Prism::Visitor has no arguments
      super()
    end

    def parent
      @current_before_action || @current_method || @current_class || @current_module || @root
    end

    def visit_module_node(node)
      previous_module = @current_module
      @current_module = parent.add_child(
        ParsedModule.new(node: node, parent: parent)
      )

      handle_comments(node)

      with_lexical_scope(node.constant_path) { super }
    ensure
      @current_module = previous_module
    end

    def visit_program_node(node)
      handle_comments(node)
      super
    end

    def visit_class_node(node)
      previous_class = @current_class

      @current_class = parent.add_child(
        ParsedClass.new(
          node: node,
          parent: parent,
          rails: @rails
        )
      )

      handle_comments(node)

      previous_class_key = @current_class_key
      # The class's full constant key, as ModelHierarchy names it. nil for a dynamic constant path.
      @current_class_key = nil
      with_lexical_scope(node.constant_path) do
        @current_class_key = @lexical_scopes.last if ModelHierarchy.extract_constant(node.constant_path)
        super
      end
    ensure
      @current_class = previous_class
      @current_class_key = previous_class_key
    end

    def visit_def_node(node)
      handle_comments(node)
      previous_method = @current_method
      parent = @current_class || @current_module || @root
      @current_method = parent.add_child(
        ParsedMethod.new(
          node: node,
          parent: parent,
          private_method: parent.private_method
        )
      )

      super
    ensure
      @current_method = previous_method
    end

    def visit_call_node(node)
      handle_comments(node)

      case node.name
      when :private, :protected, :public
        handle_visibility_call(node)
      when :t, :t!, :translate, :translate!
        # Do not process other receivers than I18n, e.g. Service.translate(:key),
        # but still visit their arguments, e.g. Service.translate(t(".key")).
        add_i18n_translation_call(node) if node.receiver.nil? || i18n_receiver?(node.receiver)
      else
        handled_call = handle_rails_call_node(node) { super } if @rails

        return if handled_call

        parent.add_call(node)

      end

      super
    end

    def visit_keyword_hash_node(node)
      handle_comments(node)
      super
    end

    def visit_statements_node(node)
      handle_comments(node)
      super
    end

    def visit_local_variable_write_node(node)
      handle_comments(node)
      super
    end

    def visit_symbol_node(node)
      handle_comments(node)
      super
    end

    def process
      @root.process
    end

    private

    def add_i18n_translation_call(node)
      args, kwargs = process_arguments(node)
      parent.add_translation_call(
        TranslationCall.new(
          node: node,
          key: args[0],
          receiver: node.receiver,
          options: kwargs,
          parent: parent
        )
      )
    end

    # Only calls directly in a class body, e.g. not in a method or a nested module.
    def handle_visibility_call(node)
      return if node.receiver || @current_class.nil? || !parent.equal?(@current_class)

      # Protected methods are not actions either.
      private_method = node.name != :public
      arguments = node.arguments&.arguments || []
      return @current_class.default_visibility!(private_method) if arguments.empty?

      arguments.each do |argument|
        name = case argument
        when Prism::DefNode then argument.name
        when Prism::SymbolNode then argument.unescaped
        when Prism::StringNode then argument.unescaped
        end
        @current_class.method_visibility!(name, private_method) if name
      end
    end

    def process_arguments(node)
      Arguments.read(node)
    end

    def handle_comments(node)
      return if node.nil?
      return if node.comments.empty?

      node.comments.each do |comment|
        content =
          comment.respond_to?(:slice) ? comment.slice : comment.location.slice
        match = content.match(MAGIC_COMMENT_PREFIX)

        next if match.nil?

        @processed_magic_comment_ids << comment.object_id

        string =
          content.gsub(MAGIC_COMMENT_PREFIX, "").delete("#").strip
        parse_result = Prism.parse(string)
        next if parse_result.respond_to?(:errors) && parse_result.errors.any?

        visitor = Visitor.new(rails: @rails)
        parse_result.value.accept(visitor)

        # Process and remap the found translation calls to be for the found comment
        visitor.process.each do |comment_node|
          parent.add_translation_call(comment_node.with_parent(parent).with_node(commented_node(node, comment)))
        end
      end
    end

    # Prism 2.0 attaches a comment on its own line to the enclosing statements,
    # Prism 1.x attached it to the next statement, or the previous one at the end.
    def commented_node(node, comment)
      return node unless node.type == :statements_node

      comment_offset = comment.location.start_offset
      node.body.find { |statement| statement.location.start_offset > comment_offset } || node.body.last || node
    end

    def i18n_receiver?(receiver)
      case receiver.type
      when :constant_read_node
        receiver.name == :I18n
      when :constant_path_node
        receiver.parent.nil? && receiver.name == :I18n
      else
        false
      end
    end

    # ---- Rails specific methods ----
    # Returns true if the node was handled
    def handle_rails_call_node(node, &)
      # First, handle calls that should be matched everywhere
      case node.name
      when :human_attribute_name
        rails_handle_human_attribute_name(node)
        return true
      when :human
        return false if node.receiver.nil? || node.receiver.name != :model_name
        rails_handle_model_name(node)
        return true
      end

      if @current_class&.controller?
        rails_handle_controller_call_node(node, &)
      elsif @current_class&.mailer?
        rails_handle_mailer_call_node(node, &)
      elsif active_record_model?
        rails_handle_model_call_node(node)
      else
        false
      end
    end

    # Error types that Rails translates itself (activemodel and activerecord `errors.messages`).
    # A model may override them, but their default text lives in Rails, not in the app's locale files.
    RAILS_DEFAULT_ERROR_TYPES = %w[
      accepted blank confirmation empty equal_to even exclusion greater_than greater_than_or_equal_to in
      inclusion invalid less_than less_than_or_equal_to model_invalid not_a_number not_an_integer odd
      other_than password_too_long present required restrict_dependent_destroy taken too_long too_short
      wrong_length
    ].freeze

    # Only ActiveRecord models: ActiveModel classes use the `activemodel` scope (#738), and other
    # classes (services, jobs, POROs) may have an unrelated `errors` or `validates`.
    def active_record_model?
      return false if @current_class_key.nil?

      hierarchy = resolved_model_hierarchy
      hierarchy.present? && hierarchy.active_record?(@current_class_key)
    end

    # Validation messages and `errors.add` in a model, see ActiveModel::Error#generate_message.
    # Always returns false so traversal continues into the arguments (e.g. `if: -> { ... }`).
    def rails_handle_model_call_node(node)
      case node.name
      when :add
        rails_handle_errors_add(node) if errors_on_self?(node.receiver)
      when :validates, :validates!
        rails_handle_validates(node, nested: true) if on_self?(node.receiver)
      when /\Avalidates_\w+_of\z/
        rails_handle_validates(node, nested: false) if on_self?(node.receiver)
      end
      false
    end

    # Options that name a message: `message:` for every validator, the rest for `length:` / `validates_length_of`.
    MESSAGE_OPTIONS = %i[message too_long too_short wrong_length].freeze

    # `errors.add(:attr, :type, message: :custom)`. Without a type Rails uses `:invalid`.
    def rails_handle_errors_add(node)
      args = node.arguments&.arguments || []
      attribute = static_symbol_or_string(args[0])
      return if attribute.nil?

      options = args.find { |arg| arg.is_a?(Prism::KeywordHashNode) }
      type_node = args[1] unless args[1].is_a?(Prism::KeywordHashNode)
      message = hash_value(options, :message)
      type_node = message if message

      type = type_node.nil? ? "invalid" : symbol_value(type_node)
      add_model_error_call(node, attribute, type) if type
    end

    # `validates :a, :b, presence: {message: :custom}` (nested) and `validates_presence_of :a, message: :custom`.
    def rails_handle_validates(node, nested:)
      args = node.arguments&.arguments || []
      attributes = args.map { |arg| static_symbol_or_string(arg) }.take_while(&:present?)
      options = args.find { |arg| arg.is_a?(Prism::KeywordHashNode) }
      return if attributes.empty? || options.nil?

      option_hashes = nested ? options.elements.filter_map { |el| el.value if el.respond_to?(:value) && el.value.is_a?(Prism::HashNode) } : [options]
      option_hashes.each do |hash|
        MESSAGE_OPTIONS.each do |option|
          type = symbol_value(hash_value(hash, option))
          next if type.nil?

          attributes.each { |attribute| add_model_error_call(node, attribute, type) }
        end
      end
    end

    def add_model_error_call(node, attribute, type)
      return if RAILS_DEFAULT_ERROR_TYPES.include?(type)

      keys = model_lookup_keys(@current_class_key).flat_map do |key_part|
        [
          "activerecord.errors.models.#{key_part}.attributes.#{attribute}.#{type}",
          "activerecord.errors.models.#{key_part}.#{type}"
        ]
      end
      keys.push("activerecord.errors.messages.#{type}", "errors.attributes.#{attribute}.#{type}", "errors.messages.#{type}")

      parent.add_translation_call(
        TranslationCall.new(
          node: node,
          key: keys.first,
          candidate_keys: keys[1..],
          receiver: nil,
          parent: parent,
          options: {}
        )
      )
    end

    # `errors` or `self.errors`, not `record.errors` (e.g. in a validator, where the model is unknown).
    def errors_on_self?(receiver)
      receiver.is_a?(Prism::CallNode) && receiver.name == :errors && receiver.arguments.nil? && on_self?(receiver.receiver)
    end

    # No receiver or `self`: `User.validates ...` in another class is about User, not the current class.
    def on_self?(receiver)
      receiver.nil? || receiver.is_a?(Prism::SelfNode)
    end

    def hash_value(hash_node, key)
      return nil if hash_node.nil?

      hash_node.elements.find do |el|
        el.is_a?(Prism::AssocNode) && el.key.is_a?(Prism::SymbolNode) && el.key.unescaped == key.to_s
      end&.value
    end

    # Only a symbol names a translation: a string message is literal text.
    def symbol_value(node)
      node.unescaped if node.is_a?(Prism::SymbolNode)
    end

    def static_symbol_or_string(node)
      node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
    end

    def rails_handle_controller_call_node(node, &)
      case node.name
      when :before_action
        rails_handle_before_action(node, &)
        true
      else
        false
      end
    end

    def rails_handle_mailer_call_node(node, &)
      case node.name
      when :mail
        _array_args, keywords = process_arguments(node)
        if keywords.key?("subject")
          # Let traversal continue so nested calls (e.g., t('.subject') or default_i18n_subject)
          # get processed by their own handlers.
          false
        else
          parent.add_translation_call(
            TranslationCall.new(
              node: node,
              receiver: nil,
              key: ".subject",
              parent: parent,
              options: {}
            )
          )
          true
        end
      when :default_i18n_subject
        parent.add_translation_call(
          TranslationCall.new(
            node: node,
            receiver: nil,
            key: ".subject",
            parent: parent,
            options: {}
          )
        )
        true
      else
        false
      end
    end

    def rails_handle_before_action(node)
      previous_before_action = @current_before_action
      before_action = ParsedBeforeAction.new(
        node: node,
        parent: @current_class
      )
      @current_class&.add_child(before_action)
      # Need to set current_before_action before processing arguments
      # since they can be lambdas that need to be processed in the context of the before_action
      @current_before_action = before_action
      array_arguments, keywords = process_arguments(node)
      # A method name. Lambdas and blocks are visited in the context of the before_action.
      # Other callbacks, such as an object or a class, cannot be followed.
      first_argument = array_arguments.first
      before_action.name = first_argument if first_argument.is_a?(String)
      before_action.only = keywords["only"]
      before_action.except = keywords["except"]

      yield
    ensure
      @current_before_action = previous_before_action
    end

    def rails_handle_model_name(node)
      _args, kwargs = process_arguments(node)

      model_name = if current_class.present? && rails_model_method_called_on_current_class?(node.receiver)
        current_class.path.flatten.map!(&:underscore).join("/")
      else
        resolve_receiver_model_key(node.receiver&.receiver)
      end

      return if model_name.nil?

      # Handle count being a symbol, e.g. count: :other
      count_key = case kwargs["count"]
      when Integer
        (kwargs["count"] > 1) ? "other" : "one"
      when "one", :one, nil
        "one"
      else
        "other"
      end

      all_keys = model_lookup_keys(model_name).flat_map do |key_part|
        [
          [:activerecord, :models, key_part, count_key].join("."),
          [:activerecord, :models, key_part].join(".")
        ]
      end

      parent.add_translation_call(
        TranslationCall.new(
          node: node,
          receiver: nil,
          key: all_keys.first,
          candidate_keys: all_keys[1..],
          parent: parent,
          options: kwargs
        )
      )
    end

    def rails_model_method_called_on_current_class?(node)
      case node.receiver&.type
      when :call_node
        node.receiver.name == :class && node.receiver.receiver&.is_a?(Prism::SelfNode)
      when nil
        true
      else
        false
      end
    end

    def rails_handle_human_attribute_name(node)
      array_args, keywords = process_arguments(node)
      # Arguments empty or cannot be processed, e.g. if it is a call
      return unless array_args.size == 1 && keywords.empty?

      attribute_name = array_args.first
      return unless attribute_name.is_a?(String)

      model_key = if current_class.present? && rails_model_method_called_on_current_class?(node)
        current_class.path.flatten.map!(&:underscore).join("/")
      else
        resolve_receiver_model_key(node.receiver)
      end
      return if model_key.nil?

      attribute_keys = human_attribute_name_keys(model_key, attribute_name)

      parent.add_translation_call(
        TranslationCall.new(
          node: node,
          key: attribute_keys.first,
          candidate_keys: attribute_keys[1..],
          receiver: nil,
          parent: parent,
          options: {}
        )
      )
    end

    def human_attribute_name_keys(model_key, attribute_name)
      lookup_keys = model_lookup_keys(model_key)

      if attribute_name.include?(".")
        namespace, _, attribute = attribute_name.rpartition(".")
        namespace = namespace.tr(".", "/")
        if attribute.present?
          attr_key = "#{namespace}.#{attribute}"
          separator = "/"
        else
          attr_key = namespace
          separator = "."
        end

        keys = lookup_keys.map { |key_part| "activerecord.attributes.#{key_part}#{separator}#{attr_key}" }
        keys << "activerecord.attributes.#{attr_key}"
        keys << "attributes.#{attr_key}"
        keys << "attributes.#{attribute}" if attribute.present?
      else
        keys = lookup_keys.map { |key_part| "activerecord.attributes.#{key_part}.#{attribute_name}" }
        keys << "attributes.#{attribute_name}"
      end
      keys
    end

    def with_lexical_scope(constant_path)
      extracted = ModelHierarchy.extract_constant(constant_path)
      return yield unless extracted

      @lexical_scopes.push(ModelHierarchy.qualify_constant(extracted[0], scopes: @lexical_scopes, anchored: extracted[1]))
      begin
        yield
      ensure
        @lexical_scopes.pop
      end
    end

    def resolve_receiver_model_key(receiver_node)
      extracted = ModelHierarchy.extract_constant(receiver_node)
      return nil unless extracted

      parts, anchored = extracted
      key = parts.join("/")
      hierarchy = resolved_model_hierarchy
      return key unless hierarchy

      hierarchy.resolve_constant(key, scopes: @lexical_scopes, anchored: anchored)
    end

    def model_lookup_keys(model_key)
      hierarchy = resolved_model_hierarchy
      return [model_key] unless hierarchy

      [model_key, *hierarchy.ancestors_for(model_key)]
    end

    def resolved_model_hierarchy
      return @resolved_model_hierarchy if defined?(@resolved_model_hierarchy)

      @resolved_model_hierarchy = @model_hierarchy.respond_to?(:call) ? @model_hierarchy.call : @model_hierarchy
    end
  end
end
