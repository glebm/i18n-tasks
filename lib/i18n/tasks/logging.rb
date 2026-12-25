# frozen_string_literal: true

require "set"

module I18n::Tasks::Logging
  module_function

  MUTEX = Mutex.new
  DEPRECATED_METHODS_WARNED = Set.new
  PROGRAM_NAME = File.basename($PROGRAM_NAME)
  UPGRADING_DOC = "https://github.com/glebm/i18n-tasks/blob/main/UPGRADING.md"
  # The note of the deprecated adapters that return the reports as Siblings, e.g. `missing_keys`.
  SIBLINGS_ADAPTER_NOTE = "Check it with empty? and key_count, or call to_siblings on it for the old shape. " \
                          "If this comes from a spec copied from an i18n-tasks template, copy the template again, " \
                          "or rename the calls in it: #{UPGRADING_DOC}"

  def warn_deprecated(message)
    log_stderr Rainbow("#{program_name}: [DEPRECATED] #{message}").yellow.bright
  end

  # @param name [String] what is deprecated
  # @return [Boolean] whether this is the first call for `name` in this process
  def first_deprecation_warning?(name)
    !!MUTEX.synchronize { DEPRECATED_METHODS_WARNED.add?(name) }
  end

  # Warns that `method_name` is deprecated, once per process.
  def warn_deprecated_method(method_name, replacement, note = nil)
    return unless first_deprecation_warning?(method_name)

    warn_deprecated "#{method_name} is deprecated and will be removed in the next major release. " \
                    "Use #{replacement} instead.#{" #{note}" if note}"
  end

  def log_verbose(message = nil)
    log_stderr Rainbow(message || yield).blue.bright if ::I18n::Tasks.verbose?
  end

  def log_warn(message)
    log_stderr Rainbow("#{program_name}: [WARN] #{message}").yellow
  end

  def log_error(message)
    log_stderr Rainbow("#{program_name}: #{message}").red.bright
  end

  def log_stderr(*args)
    # We don't want output from different threads to get intermixed.
    MUTEX.synchronize do
      warn(*args)
    end
  end

  def program_name
    PROGRAM_NAME
  end
end
