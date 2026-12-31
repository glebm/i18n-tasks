# frozen_string_literal: true

module I18n::Tasks::Prune
  # @return [Data::LocaleForest] per locale, the keys that the base locale does not have.
  def prunable_locale_forest(base_locale:, locales:)
    locales.each_with_object(I18n::Tasks::Data::LocaleForest.new) do |locale, forest|
      # missing_diff_keys(base, locale) returns the keys of `locale` that `base` does not have
      forest.merge! locale => missing_diff_keys(base_locale, locale)
    end
  end
end
