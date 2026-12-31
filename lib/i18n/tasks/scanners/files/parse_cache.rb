# frozen_string_literal: true

require "i18n/tasks/concurrent/cache"

module I18n::Tasks::Scanners::Files
  # Keeps what the scanners of a task build from many files, such as the model hierarchy, so that it is built once.
  #
  # @note This class is thread-safe.
  class ParseCache
    def initialize
      @persistent_cache = ::I18n::Tasks::Concurrent::Cache.new
    end

    # @param key [Object] identifies a lightweight shared artifact cached for the cache's lifetime.
    # @yieldreturn the cached artifact.
    def fetch_persistent(key, &)
      @persistent_cache.fetch(key, &)
    end
  end
end
