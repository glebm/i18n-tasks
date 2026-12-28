# frozen_string_literal: true

require_relative "extension"
require_relative "../extensions/rails_extensions"

module I18n::Tasks::Scanners::PrismExtensions
  # @deprecated Use {Extensions::RailsExtensions}.
  module RailsExtensions
    CURRENT = I18n::Tasks::Scanners::Extensions::RailsExtensions
    private_constant :CURRENT

    VIEWS_ROOT = CURRENT::VIEWS_ROOT
    COMPONENTS_ROOT = CURRENT::COMPONENTS_ROOT

    class Views < CURRENT::Views
      include NodeFormat
    end

    class ViewComponent < CURRENT::ViewComponent
      include NodeFormat
    end

    class Controller < CURRENT::Controller
      include NodeFormat
    end

    class Mailer < CURRENT::Mailer
      include NodeFormat
    end

    ALL = [Views, ViewComponent, Controller, Mailer].freeze
  end
end
