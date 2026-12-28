# frozen_string_literal: true

require_relative "node_format"

module I18n::Tasks::Scanners::PrismExtensions
  # @deprecated Use {Extensions::Extension}.
  class Extension < I18n::Tasks::Scanners::Extensions::Extension
    include NodeFormat
  end
end
