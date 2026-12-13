# frozen_string_literal: true

# Selects the keys that `i18n-tasks translate` sends to a translation backend.
module I18n::Tasks::TranslateKeys
  # The keys of the `from` locale that match `pattern`, under a root for each of `locales`, ready for `translate_forest`.
  #
  # A key matches when it or one of its parent keys matches the pattern, so `cart` selects every key under `cart`,
  # and `cart.items` selects all of its plural forms.
  #
  # A key is left out for a locale when `translate-missing` would leave it out had it been missing there:
  # it is external to that locale, or `ignore_missing` (or `ignore`) matches it.
  #
  # A plural form is left out for a locale whose value for that key already has plural forms but not this one,
  # e.g. `one` for Japanese, which only has `other`.
  #
  # @param locales [Array<String>] the locales to translate to. `from` is left out.
  # @param from [String] the locale to translate from.
  # @param pattern [String, Regexp] the key pattern, see `KeyPatternMatching#compile_key_pattern`.
  # @return [I18n::Tasks::Data::Tree::Siblings]
  def keys_to_translate(locales:, pattern:, from: base_locale)
    pattern_re = compile_key_pattern(pattern)
    source = own_locale_tree(from).select_keys { |key, _node| key_or_parent_matches?(key, pattern_re) }
    (locales - [from]).each_with_object(empty_forest) do |locale, forest|
      target = own_locale_tree(locale)
      forest.merge!(
        source.select_keys { |key, _node| key_to_translate?(target, locale, key, from) }.set_root_key!(locale)
      )
    end
  end

  # The plural forms that a locale has for the translated keys, but the source locale does not,
  # e.g. `few` and `many` for Russian when translating from English. A backend cannot write them, so they keep their
  # earlier value.
  #
  # @param forest [I18n::Tasks::Data::Tree::Siblings] as returned by {#keys_to_translate}.
  # @return [Array<String>] full keys, including the locale.
  def plural_forms_not_translated(forest)
    forest.flat_map do |root|
      plural_nodes(root.children).flat_map do |node|
        key = node.full_key(root: false)
        translated = node.children.map(&:key)
        existing = own_locale_tree(root.key).get("#{root.key}.#{key}")
        next [] unless existing&.children && plural_forms?(existing.children)

        (existing.children.map(&:key) - translated).map { |form| "#{root.key}.#{key}.#{form}" }
      end
    end
  end

  private

  def key_or_parent_matches?(key, pattern_re)
    parts = split_key(key)
    (1..parts.size).any? { |n| parts.first(n).join(".").match?(pattern_re) }
  end

  def key_to_translate?(target, locale, key, from)
    key_or_plural = depluralize_key(key, from)
    return false if external_key?(key_or_plural, locale) || ignore_key?(key_or_plural, :missing, locale)
    return true if key_or_plural == key

    # A plural form: keep to the forms the locale has, if it has any for this key.
    existing = target.get("#{locale}.#{key_or_plural}")
    return true unless existing&.children && plural_forms?(existing.children)

    existing.children.any? { |node| node.key == last_key_part(key) }
  end
end
