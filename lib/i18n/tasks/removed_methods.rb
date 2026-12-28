# frozen_string_literal: true

module I18n::Tasks
  # Methods removed in 2.0 that specs copied from the templates of i18n-tasks before 1.3 call. They fail with what to
  # call instead, as the copies are in the apps, where updating the gem does not change them.
  module RemovedMethods
    {
      missing_keys: :missing_locale_forest,
      unused_keys: :unused_locale_forest,
      inconsistent_interpolations: :inconsistent_interpolations_locale_forest
    }.each do |name, replacement|
      define_method(name) do |*, **|
        fail CommandError, "#{name} was removed in i18n-tasks 2.0. If this comes from a spec copied from an i18n-tasks " \
                           "template, copy the template again. Otherwise use #{replacement}, with key_count instead " \
                           "of leaves.count. See #{Logging::UPGRADING_DOC}"
      end
    end
  end
end
