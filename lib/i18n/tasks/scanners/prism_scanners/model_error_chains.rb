# frozen_string_literal: true

module I18n::Tasks::Scanners::PrismScanners
  # The keys that Rails looks up for the errors that a call adds to a model, see ActiveModel::Error#generate_message.
  #
  # Reads the model hierarchy only when the chains are asked for: most models have validations that only need them for
  # `unused`, and a file that needs the hierarchy while it is scanned is scanned twice.
  #
  # @!attribute hierarchy [#call] returns the {ModelHierarchy}
  # @!attribute class_key [String] the class with the call
  # @!attribute errors [Array<Array(String, String, Boolean)>] the attribute and type of each error, and whether only the
  #   first key counts
  ModelErrorChains = Struct.new(:hierarchy, :class_key, :errors) do
    # @return [String] the most specific key of the first error, without the hierarchy
    def key
      attribute, type, = errors.first
      "activerecord.errors.models.#{class_key}.attributes.#{attribute}.#{type}"
    end

    # @return [Array<Array<String>>] the keys that each class with records looks up for each error, in order. Empty if the
    #   class is not an Active Record model.
    def chains
      models = hierarchy.call
      return [] unless models&.active_record?(class_key)

      errors.flat_map do |attribute, type, first_only|
        error_chains = self.class.for_error(models, class_key, attribute, type)
        first_only ? error_chains.map { |keys| keys.first(1) } : error_chains
      end
    end

    # Rails looks the message up from the class of the record, which may be a subclass of the class with the call.
    # @param hierarchy [ModelHierarchy]
    # @return [Array<Array<String>>] the keys that each class with records looks up, in order
    def self.for_error(hierarchy, class_key, attribute, type)
      shared = shared_keys(attribute, type)
      models = [class_key, *hierarchy.descendants_for(class_key)].reject { |model| hierarchy.abstract?(model) }
      models.map do |model|
        own = [model, *hierarchy.ancestors_for(model)].flat_map do |key_part|
          ["activerecord.errors.models.#{key_part}.attributes.#{attribute}.#{type}", "activerecord.errors.models.#{key_part}.#{type}"]
        end
        own + shared
      end
    end

    # @return [Array<String>] the keys that every model looks up after its own, in order
    def self.shared_keys(attribute, type)
      ["activerecord.errors.messages.#{type}", "errors.attributes.#{attribute}.#{type}", "errors.messages.#{type}"]
    end
  end
end
