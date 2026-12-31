# frozen_string_literal: true

require "prism/visitor"
require_relative "nodes"
require_relative "arguments"
require_relative "magic_comment"
require_relative "model_hierarchy"
require_relative "rails_error_types"
require_relative "../extensions/extension_set"
require_relative "../extensions/translation_method"

# Implementation of Prism::Visitor (https://ruby.github.io/prism/rb/Prism/Visitor.html)
# It processes the parsed AST from Prism and creates a new AST with the nodes defined in prism_scanners/nodes.rb
# It defines processing of arguments in a way that is needed for the translation calls.
# The argument `rails` is used to determine if the scanner should handle Rails specific calls, such as
# `before_action`, `human_attribute_name`, and `model_name.human`.
# Calls are matched by `extensions`, an Extensions::ExtensionSet: TranslationMethod, then the extensions listed
# in `search.extensions`.

module I18n::Tasks::Scanners::PrismScanners
  class Visitor < Prism::Visitor # rubocop:disable Metrics/ClassLength
    attr_reader(:calls, :current_module, :current_class, :current_method, :root, :processed_magic_comment_ids)

    VISIBILITY_CALLS = %i[private protected public].freeze
    TRANSLATE_CALLS = %i[t t! translate translate!].freeze
    SEND_CALLS = %i[send public_send __send__].freeze
    BUILT_IN_EXTENSIONS = I18n::Tasks::Scanners::Extensions::ExtensionSet.new(
      [I18n::Tasks::Scanners::Extensions::TranslationMethod.new(scanner: nil)]
    )

    # @param extensions [Extensions::ExtensionSet] the translation calls (TranslationMethod), then the extensions from
    #   `search.extensions`, read with the scanner's `search.strict`. Without a scanner, keys are read strictly.
    # @param scopes_extensions [Array<Extensions::Extension>] the extensions that resolve relative keys, in order.
    # @param context [Extensions::Context, nil] reused for the calls of this visitor, e.g. one per scanner, as
    #   ERB files are scanned with a visitor for each piece of code.
    def initialize(rails: false, file_path: nil, model_hierarchy: nil, extensions: BUILT_IN_EXTENSIONS,
      scopes_extensions: nil, context: nil)
      @calls = []
      @extensions = extensions

      @current_module = nil
      @current_class = nil
      @current_method = nil
      @root = Root.new(file_path:, rails: rails, scopes_extensions:)
      # One context for every call, pointed at this visitor and the current node before the extensions run.
      @context = context || I18n::Tasks::Scanners::Extensions::Context.new(node: @root)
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

      # Order: the extensions (translation calls, then those from the config), then the Rails rules.
      if VISIBILITY_CALLS.include?(node.name)
        handle_visibility_call(node)
      else
        add_plural_hints(node)
        unless add_matches(node, @extensions)
          handled_call = handle_rails_call_node(node) { super } if @rails
          return if handled_call
        end

        # Recorded even when an extension claims it, so that controller actions still get the translation calls of
        # the methods they call.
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

    # For {Extensions::Context#model_key}.
    def model_key(node)
      if node.nil? || node.is_a?(Prism::SelfNode) || self_class?(node)
        current_model_key
      else
        resolve_receiver_model_key(node)
      end
    end

    # For {Extensions::Context#model_ancestors}.
    def model_ancestors(model_key)
      model_lookup_keys(model_key).drop(1)
    end

    # For {Extensions::Context#model_includes}.
    def model_includes(model_key)
      resolved_model_hierarchy&.includes_for(model_key) || []
    end

    private

    # @return [String, nil] the model key of the current class, e.g. "admin/user".
    def current_model_key
      current_class&.path&.flatten&.map!(&:underscore)&.join("/")
    end

    # `self.class`, as in an instance method of the model.
    def self_class?(node)
      node.is_a?(Prism::CallNode) && node.name == :class && node.receiver.is_a?(Prism::SelfNode) && node.arguments.nil?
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

    # Records the matches of the first extension in the set that matches the call.
    # @return [Boolean] whether an extension matched the call
    def add_matches(node, extensions)
      @context.visitor = self
      @context.node = parent
      matches = extensions.match(node, @context)
      return false unless matches

      matches.each do |match|
        parent.add_translation_call(
          TranslationCall.new(
            node: node,
            key: match.key,
            raw_key: match.raw_key,
            receiver: nil,
            options: match.options || {},
            candidate_keys: match.candidate_keys,
            default_arg: match.default_arg,
            plural: match.plural,
            parent: parent
          )
        )
      end
      true
    end

    # Records the keys that a translation call may look up with `count:` without using them as its key, for `missing`
    # to check their plural forms (see Results::Occurrence#hint): `default: :key` fallbacks, Array keys, interpolated
    # keys with some static text, e.g. `t("items.#{type}", count: n)` with `search.strict: true`, and the keys of
    # calls on other receivers, e.g. `helpers.t("items", count: n)`, or through `send(:t, ...)`.
    # Calls known not to pass `count:` are left out.
    def add_plural_hints(node)
      if TRANSLATE_CALLS.include?(node.name)
        add_plural_hints_for(node, key_index: 0, own_key: !i18n_receiver?(node.receiver))
      elsif SEND_CALLS.include?(node.name) && translate_name?(node.arguments&.arguments&.first)
        add_plural_hints_for(node, key_index: 1, own_key: true)
      end
    end

    def add_plural_hints_for(node, key_index:, own_key:)
      # Most calls are `t("key", ...)` on I18n or no receiver, with no default: Symbol: skip them without reading them
      options = Arguments.options_node(node)
      return unless own_key || hint_shape?(node.arguments&.arguments&.[](key_index), options)

      plural = Arguments.plural(node, positional: key_index + 1)
      return if plural == false

      args, = Arguments.read(node, strict: false)
      scope = options && Arguments.keywords(options, strict: false)["scope"]
      static_scope = scope.nil? || scope.is_a?(String) || (scope.is_a?(Array) && scope.all?(String))
      return unless static_scope

      key = args[key_index]
      keys = Arguments.default_keys(node)
      if key.is_a?(Array)
        keys.concat(key)
      elsif key.is_a?(String) && (own_key || key.include?("\#{"))
        keys << key
      end

      keys.each do |hint_key|
        next unless hint_key.is_a?(String) && !hint_key.empty?

        # I18n drops a leading dot, so `I18n.t("x", default: :".key")`, and `t` in controllers and mailers, look up
        # `key`. Only Rails' view helper resolves it like `t(".key")`: for calls without a receiver, record both.
        if hint_key.start_with?(".")
          absolute = hint_key.sub(/\A\.+/, "")
          hint_keys = node.receiver ? [absolute] : [hint_key, absolute]
        else
          hint_keys = [hint_key]
        end
        hint_keys.each do |key|
          next if key.empty?

          parent.add_translation_call(
            TranslationCall.new(
              node:, key:, receiver: nil, options: scope ? {"scope" => scope} : {}, parent:, plural:, hint: true
            )
          )
        end
      end
    end

    # Whether the key is an Array or interpolated, or there is a `default:` keyword, which may hold Symbols.
    def hint_shape?(key, options)
      return true if key.is_a?(Prism::ArrayNode) || key.is_a?(Prism::InterpolatedStringNode) ||
        key.is_a?(Prism::InterpolatedSymbolNode)

      options&.elements&.any? do |element|
        element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) && element.key.unescaped == "default"
      end
    end

    # @return [Boolean] whether the receiver is none or I18n, as the translation calls the scanner reads have.
    def i18n_receiver?(node)
      node.nil? || (node.is_a?(Prism::ConstantReadNode) && node.name == :I18n) ||
        (node.is_a?(Prism::ConstantPathNode) && node.parent.nil? && node.name == :I18n)
    end

    def translate_name?(node)
      (node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)) && TRANSLATE_CALLS.include?(node.unescaped.to_sym)
    end

    def handle_comments(node)
      return if node.nil?
      return if node.comments.empty?

      node.comments.each do |comment|
        next unless MagicComment.match?(comment)

        @processed_magic_comment_ids << comment.object_id

        program = MagicComment.parse(comment)
        next if program.nil?

        visitor = Visitor.new(rails: @rails, extensions: @extensions)
        program.accept(visitor)

        # Process and remap the found translation calls to be for the found comment
        visitor.process.each do |comment_node|
          parent.add_translation_call(
            comment_node.with_parent(parent).with_node(commented_node(node, comment)).with_plural(nil)
          )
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

    # ---- Rails specific methods ----
    # Returns true if the node was handled
    def handle_rails_call_node(node, &)
      # First, handle calls that should be matched everywhere
      case node.name
      when :human_attribute_name
        rails_handle_human_attribute_name(node)
        # The arguments may hold translation calls, e.g. `default: t("unknown")`
        yield
        return true
      when :human
        # Any other receiver, e.g. a String, may have no name
        return false unless node.receiver.is_a?(Prism::CallNode) && node.receiver.name == :model_name

        rails_handle_model_name(node)
        yield
        return true
      end

      if @current_class&.controller?
        rails_handle_controller_call_node(node, &)
      elsif @current_class&.mailer?
        rails_handle_mailer_call_node(node, &)
      elsif model_error_call?(node) && active_record_model?
        rails_handle_model_call_node(node)
      else
        false
      end
    end

    # Checked before the class, as looking the class up in the hierarchy costs more, and most calls are others.
    def model_error_call?(node)
      case node.name
      when :add then errors_on_self?(node.receiver)
      when :validates, :validates!, VALIDATES_OF_CALL, *IMPLICIT_VALIDATION_CALLS then on_self?(node.receiver)
      else false
      end
    end

    # Only ActiveRecord models: Active Model classes, whose messages are under `activemodel.errors`, and other
    # classes (services, jobs, POROs), which may have an unrelated `errors` or `validates`, are not scanned.
    def active_record_model?
      return false if @current_class_key.nil?

      hierarchy = resolved_model_hierarchy
      hierarchy.present? && hierarchy.active_record?(@current_class_key)
    end

    VALIDATES_OF_CALL = /\Avalidates_(?:\w+_of|associated)\z/

    # Calls that make Rails add errors of its own, e.g. `belongs_to :owner` adds `:required`.
    IMPLICIT_VALIDATION_CALLS = %i[
      belongs_to delegated_type has_one has_many has_and_belongs_to_many has_secure_password enum
    ].freeze

    # The calls of {#model_error_call?} in a model, see ActiveModel::Error#generate_message.
    # Always returns false so traversal continues into the arguments (e.g. `if: -> { ... }`).
    def rails_handle_model_call_node(node)
      case node.name
      when :add
        rails_handle_errors_add(node)
      when :validates, :validates!
        rails_handle_validates(node)
      when :has_secure_password
        rails_handle_secure_password(node)
      when :enum
        rails_handle_enum(node)
      when *IMPLICIT_VALIDATION_CALLS
        rails_handle_association(node)
      else
        rails_handle_validates_of(node)
      end
      false
    end

    # `errors.add(:attr, :type, message: :custom)`. Without a type Rails uses `:invalid`.
    def rails_handle_errors_add(node)
      args = node.arguments&.arguments || []
      attribute = static_symbol_or_string(args[0])
      return if attribute.nil?

      type_node = args[1] unless args[1].is_a?(Prism::KeywordHashNode)
      type = type_node.nil? ? "invalid" : symbol_value(type_node)
      add_model_errors(node, [attribute], [[type, hash_value(keyword_options(node), :message)]])
    end

    # `validates :a, :b, presence: {message: :custom}, length: {maximum: 5}`
    def rails_handle_validates(node)
      attributes = attribute_arguments(node)
      return if attributes.empty?

      options = keyword_options(node)
      options&.elements&.each do |element|
        next unless element.is_a?(Prism::AssocNode) && !false_or_nil?(element.value)

        validator = static_symbol_or_string(element.key)
        add_validator_errors(node, attributes, validator, element.value, options) if validator
      end
    end

    # `validates_presence_of :a, :b, message: :custom`
    def rails_handle_validates_of(node)
      validator = node.name.to_s.delete_prefix("validates_").delete_suffix("_of")
      validator = "length" if validator == "size"
      attributes = attribute_arguments(node)
      add_validator_errors(node, attributes, validator, keyword_options(node)) if attributes.any?
    end

    # @param options [Prism::Node, nil] see {RailsErrorTypes.for_validator}
    # @param shared [Prism::Node, nil] see {RailsErrorTypes.for_validator}
    def add_validator_errors(node, attributes, validator, options, shared = nil)
      hash = options if options.is_a?(Prism::HashNode) || options.is_a?(Prism::KeywordHashNode)
      message = hash_value(hash, :message)
      types = RailsErrorTypes.for_validator(validator, options, shared)
      # A custom validator: only its message is known
      types = [nil] if types.empty?
      # Rails adds the error of a confirmation to the confirmation attribute, e.g. `password_confirmation`
      attributes = attributes.map { |attribute| "#{attribute}_confirmation" } if validator == "confirmation"
      # `length:` also has an option for the message of each type, e.g. `too_short: :custom`
      errors = types.map { |type| [type, message || (hash_value(hash, type) if validator == "length")] }
      add_model_errors(node, attributes, errors)
    end

    # See ActiveRecord::Associations::Builder and ActiveRecord::AutosaveAssociation.
    def rails_handle_association(node)
      name = static_symbol_or_string(node.arguments&.arguments&.first)
      return if name.nil?

      options = keyword_options(node)
      collection = node.name == :has_many || node.name == :has_and_belongs_to_many
      types = []
      types << "required" if required_association?(node.name, options)
      # An invalid associated record. With `autosave: true`, its own errors are copied instead.
      validate = hash_value(options, :validate)
      types << "invalid" if validate.nil? ? collection : !false_or_nil?(validate)
      add_model_errors(node, [name], types.map { |type| [type, nil] })

      if symbol_value(hash_value(options, :dependent)) == "restrict_with_error"
        add_model_errors(node, ["base"], [["restrict_dependent_destroy.#{collection ? "has_many" : "has_one"}", nil]])
      end
    end

    # A `belongs_to` is required by default since `config.load_defaults 5.0`, which is not read.
    def required_association?(call_name, options)
      required = hash_value(options, :required)
      return !false_or_nil?(required) if required
      return false unless call_name == :belongs_to || call_name == :delegated_type

      !hash_value(options, :optional).is_a?(Prism::TrueNode)
    end

    # See ActiveModel::SecurePassword.
    def rails_handle_secure_password(node)
      validations = hash_value(keyword_options(node), :validations)
      return if validations && false_or_nil?(validations)

      attribute = attribute_arguments(node).first || "password"
      # Rails 7.0 and older add `:too_long` instead of `:password_too_long`
      add_model_errors(node, [attribute], [["blank", nil], ["password_too_long", nil], ["too_long", nil]])
      add_model_errors(node, ["#{attribute}_challenge"], [["invalid", nil]])
      add_validator_errors(node, [attribute], "confirmation", nil)
    end

    # `enum :status, %i[draft published], validate: true`
    def rails_handle_enum(node)
      attributes = attribute_arguments(node).first(1)
      validate = hash_value(keyword_options(node), :validate)
      return if attributes.empty? || validate.nil? || false_or_nil?(validate)

      add_validator_errors(node, attributes, "inclusion", validate)
    end

    # Records the errors that a call may add to each attribute.
    # @param errors [Array<Array(String, Prism::Node)>] the type, nil if unknown, and the node of its `message:`, if any
    def add_model_errors(node, attributes, errors)
      # Rails drops an index, e.g. `errors.add("tags[0]", :invalid_tag)`
      attributes = attributes.map { |attribute| attribute.gsub(/\[\d+\]/, "") }
      optional_chains = []
      errors.map { |type, message| [symbol_value(message) || type, !message.nil? && symbol_value(message).nil?] }.uniq.each do |type, text|
        next if type.nil?

        attributes.each do |attribute|
          if text
            # Rails uses a text given as `message:` as the default of the first key, and looks up no other
            optional_chains.concat(model_error_chains(attribute, type).map { |chain| chain.first(1) })
          elsif RailsErrorTypes::ALL.include?(type)
            optional_chains.concat(model_error_chains(attribute, type))
          else
            add_model_error_call(node, attribute, type)
          end
        end
      end
      add_optional_error_call(node, optional_chains) if optional_chains.any?
    end

    # An error whose text the app may leave to Rails or to the call. See Results::Occurrence#optional.
    def add_optional_error_call(node, chains)
      parent.add_translation_call(
        TranslationCall.new(
          node:, key: chains.first.first, candidate_chains: chains, receiver: nil, parent:, options: {}, optional: true
        )
      )
    end

    # An error that has no text unless the app has one.
    # An abstract class has no records: a message found nowhere is reported under the key that all its subclasses read.
    def add_model_error_call(node, attribute, type)
      chains = model_error_chains(attribute, type)
      keys = chains.flatten
      keys = shared_error_keys(attribute, type) + keys if resolved_model_hierarchy.abstract?(@current_class_key)
      keys.uniq!

      parent.add_translation_call(
        TranslationCall.new(
          node: node,
          key: keys.first,
          candidate_keys: keys[1..],
          candidate_chains: chains.presence,
          receiver: nil,
          parent: parent,
          options: {}
        )
      )
    end

    # Rails looks the message up from the class of the record, which may be a subclass of the current class.
    # @return [Array<Array<String>>] the keys that each class with records looks up, in order
    def model_error_chains(attribute, type)
      hierarchy = resolved_model_hierarchy
      shared = shared_error_keys(attribute, type)
      models = [@current_class_key, *hierarchy.descendants_for(@current_class_key)].reject { |model| hierarchy.abstract?(model) }
      models.map { |model| model_error_keys(model, attribute, type) + shared }
    end

    # @return [Array<String>] the keys that every model looks up after its own, in order
    def shared_error_keys(attribute, type)
      ["activerecord.errors.messages.#{type}", "errors.attributes.#{attribute}.#{type}", "errors.messages.#{type}"]
    end

    # @return [Array<String>] the keys of the model and its parents, in Rails' lookup order
    def model_error_keys(model, attribute, type)
      model_lookup_keys(model).flat_map do |key_part|
        ["activerecord.errors.models.#{key_part}.attributes.#{attribute}.#{type}", "activerecord.errors.models.#{key_part}.#{type}"]
      end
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

    # @return [Array<String>] the names before the options, up to one that cannot be read
    def attribute_arguments(node)
      (node.arguments&.arguments || []).map { |arg| static_symbol_or_string(arg) }.take_while(&:present?)
    end

    def keyword_options(node)
      node.arguments&.arguments&.find { |arg| arg.is_a?(Prism::KeywordHashNode) }
    end

    def false_or_nil?(node)
      node.is_a?(Prism::FalseNode) || node.is_a?(Prism::NilNode)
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

    def rails_handle_mailer_call_node(node)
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
              options: {},
              # Rails looks up the subject without `count:`
              plural: false
            )
          )
          # e.g. `mail(from: t("mailers.from"))`
          yield
          true
        end
      when :default_i18n_subject
        parent.add_translation_call(
          TranslationCall.new(
            node: node,
            receiver: nil,
            key: ".subject",
            parent: parent,
            options: {},
            # The interpolations are passed to the lookup, so they may include `count:`
            plural: Arguments.plural(node, positional: 0)
          )
        )
        yield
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
      # Method names. Lambdas and blocks are visited in the context of the before_action.
      # Other callbacks, such as an object or a class, cannot be followed.
      before_action.names = array_arguments.grep(String)
      before_action.only = keywords["only"]
      before_action.except = keywords["except"]

      yield
    ensure
      @current_before_action = previous_before_action
    end

    def rails_handle_model_name(node)
      _args, kwargs = process_arguments(node)

      model_name = if current_class.present? && rails_model_method_called_on_current_class?(node.receiver)
        current_model_key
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

      scope = model_i18n_scope(model_name)
      all_keys = model_lookup_keys(model_name).flat_map do |key_part|
        [
          [scope, :models, key_part, count_key].join("."),
          [scope, :models, key_part].join(".")
        ]
      end

      parent.add_translation_call(
        TranslationCall.new(
          node: node,
          receiver: nil,
          key: all_keys.first,
          candidate_keys: all_keys[1..],
          parent: parent,
          options: kwargs,
          # Rails passes `count:` to look up the model name
          plural: true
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
      # Arguments empty or cannot be processed, e.g. if it is a call.
      # Other options, e.g. `default:`, may stop Rails from using the key.
      return unless array_args.size == 1 && keywords.except("count").empty?

      attribute_name = array_args.first
      return unless attribute_name.is_a?(String)

      model_key = if current_class.present? && rails_model_method_called_on_current_class?(node)
        current_model_key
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
          options: keywords,
          # Rails passes `count:` to look up the attribute name
          plural: true
        )
      )
    end

    def human_attribute_name_keys(model_key, attribute_name)
      lookup_keys = model_lookup_keys(model_key)
      scope = model_i18n_scope(model_key)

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

        keys = lookup_keys.map { |key_part| "#{scope}.attributes.#{key_part}#{separator}#{attr_key}" }
        keys << "#{scope}.attributes.#{attr_key}"
        keys << "attributes.#{attr_key}"
        keys << "attributes.#{attribute}" if attribute.present?
      else
        keys = lookup_keys.map { |key_part| "#{scope}.attributes.#{key_part}.#{attribute_name}" }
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

    # @return ["activerecord", "activemodel"]
    def model_i18n_scope(model_key)
      resolved_model_hierarchy&.i18n_scope(model_key) || "activerecord"
    end

    def resolved_model_hierarchy
      return @resolved_model_hierarchy if defined?(@resolved_model_hierarchy)

      @resolved_model_hierarchy = @model_hierarchy.respond_to?(:call) ? @model_hierarchy.call : @model_hierarchy
    end
  end
end
