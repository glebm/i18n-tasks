# frozen_string_literal: true

require "set"

module I18n::Tasks::Logging
  module_function

  MUTEX = Mutex.new
  DEPRECATED_METHODS_WARNED = Set.new
  PROGRAM_NAME = File.basename($PROGRAM_NAME)

  def warn_deprecated(message)
    log_stderr Rainbow("#{program_name}: [DEPRECATED] #{message}").yellow.bright
  end

  # Warns that `method_name` is deprecated, once per process.
  def warn_deprecated_method(method_name, replacement, note = nil)
    first = MUTEX.synchronize { DEPRECATED_METHODS_WARNED.add?(method_name) }
    return unless first

    warn_deprecated "#{method_name} is deprecated and will be removed in the next major release. " \
                    "Use #{replacement} instead.#{" #{note}" if note}"
  end

  def log_verbose(message = nil)
    log_info Rainbow(message || yield).blue.bright if ::I18n::Tasks.verbose?
  end

  def log_info(message)
    log_out message unless ::I18n::Tasks.quiet?
  end

  def log_out(message)
    log_stderr message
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
