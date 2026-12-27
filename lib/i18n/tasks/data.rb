# frozen_string_literal: true

require "i18n/tasks/data/file_system"
require "i18n/tasks/data/locale_forest"
require "i18n/tasks/data/locale_view"

module I18n::Tasks
  module Data
    DATA_DEFAULTS = {
      adapter: "I18n::Tasks::Data::FileSystem"
    }.freeze

    # I18n data provider
    # @see I18n::Tasks::Data::FileSystem
    def data
      @data ||= begin
        data_config = (config[:data] || {}).deep_symbolize_keys
        data_config[:base_locale] = base_locale
        data_config[:locales] = config[:locales]
        adapter_class = data_config[:adapter].presence || data_config[:class].presence || DATA_DEFAULTS[:adapter]
        adapter_class = adapter_class.to_s
        adapter_class = "I18n::Tasks::Data::FileSystem" if adapter_class == "file_system"
        data_config.except!(:adapter, :class)
        adapter = ActiveSupport::Inflector.constantize(adapter_class).new data_config
        # Wrap reload to invalidate key_value? cache
        task = self
        adapter.define_singleton_method(:reload) do
          task.invalidate_key_value_cache!
          super()
        end
        adapter
      end
    end

    def empty_forest
      ::I18n::Tasks::Data::Tree::Siblings.new
    end

    # @return [Data::LocaleView] the stored trees of every locale in the files read for `locales`, not copies,
    #   including the locales that are not in `locales` (e.g. `en-GB` keys in `en.yml`).
    def data_view(locales = self.locales)
      LocaleView.new(locales) { |locale| data[locale] }
    end

    # @return [LocaleForest] a copy of the stored trees of every locale in the files read for `locales`, to change and
    #   write back with {#write_locale_forest!}.
    def locale_forest_copy(locales = self.locales)
      data_view(locales).to_locale_forest
    end

    # Writes every locale of the forest, e.g. a {#locale_forest_copy} that a command changed. A locale whose tree is
    # empty is written empty. The forest's trees are put under locale roots in place, as custom data adapters expect
    # them: do not use the forest afterwards.
    # @param forest [LocaleForest]
    def write_locale_forest!(forest)
      data.write forest.to_siblings!(keep_empty: true)
    end

    # @deprecated Use {#locale_forest_copy}, and `to_siblings(keep_empty: true)` on it for a forest whose roots are the
    #   locales. To read the stored trees without copying them, use {#data_view}.
    # @return [Siblings] a copy of the stored trees.
    def data_forest(locales = self.locales)
      warn_deprecated_method "data_forest", "locale_forest_copy(locales).to_siblings(keep_empty: true)"
      locales.inject(empty_forest) do |tree, locale|
        tree.merge! data[locale]
      end
    end

    # @return [Data::Tree::Siblings] a copy of the stored key tree of the locale, without the locale root.
    #   Files read from `data.read` paths without `%{locale}` hold other locales too, these are left out.
    def locale_tree(locale)
      LocaleForest.detach(locale_tree_view(locale))
    end

    # @return [Data::Tree::Siblings] the stored children of the locale root, not a copy: do not modify them.
    #   Cheaper than {#locale_tree} for read-only lookups. Their nodes still have the locale root as an ancestor,
    #   so their full keys omit the locale only with `root: false`, and the trees derived from them with
    #   `select_keys` are key trees (no locale root).
    def locale_tree_view(locale)
      data[locale].detect { |node| node.key == locale.to_s }&.children || empty_forest
    end

    def t(key, locale = base_locale)
      data.t(key, locale)
    end

    def tree(sel)
      data[split_key(sel, 2).first][sel].try(:children)
    end

    def node(key, locale = base_locale)
      data[locale]["#{locale}.#{key}"]
    end

    def build_tree(hash)
      I18n::Tasks::Data::Tree::Siblings.from_nested_hash(hash)
    end

    def t_proc(locale = base_locale)
      @t_proc ||= {}
      @t_proc[locale] ||= proc { |key| t(key, locale) }
    end

    # whether the value for key exists in locale (defaults: base_locale)
    def key_value?(key, locale = base_locale)
      @key_value_cache ||= {}
      locale_cache = (@key_value_cache[locale] ||= build_key_value_set(locale))
      locale_cache.include?(key)
    end

    def external_key?(key, locale = base_locale)
      data.external(locale)[locale.to_s][key]
    end

    def invalidate_key_value_cache!
      @key_value_cache = nil
    end

    # Normalize all the locale data in the store (by writing to the store).
    #
    # @param [Array<String>] locales locales to normalize. Default: all.
    # @param [Boolean] force_pattern_router Whether to use pattern router regardless of the config.
    def normalize_store!(locales: nil, force_pattern_router: false)
      locales ||= self.locales
      router = force_pattern_router ? ::I18n::Tasks::Data::Router::PatternRouter.new(data, data.config) : data.router
      data.with_router(router) do
        Array(locales).each do |target_locale|
          # The store handles actual normalization:
          data[target_locale] = data[target_locale]
        end
      end
    end

    # @param [Array<String>] locales locales to check. Default: all.
    # @return [Array<String>] paths to data that requires normalization
    def non_normalized_paths(locales: nil)
      Array(locales || self.locales).flat_map { |locale| data.non_normalized_paths(locale) }
    end

    private

    def build_key_value_set(locale)
      keys = Set.new
      data[locale].nodes { |node| keys << node.full_key(root: false) unless node.key.nil? }
      keys
    end
  end
end
