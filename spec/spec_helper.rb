# frozen_string_literal: true

if ENV["COVERAGE"] && !%w[rbx jruby].include?(RUBY_ENGINE)
  require "simplecov"

  SimpleCov.start do
    enable_coverage :branch
    # Just below the figures without the real translation API specs, which run only where their keys are set.
    # Raise them when coverage goes up. Checked in CI only, as a run of some spec files falls below them.
    minimum_coverage line: 90, branch: 75 if ENV["CI"]
    add_filter "/spec/"
    formatter SimpleCov::Formatter::HTMLFormatter unless ENV["CI"]
  end

  SimpleCov.command_name "RSpec"
end

$LOAD_PATH << File.expand_path("lib", __dir__)

require "i18n/tasks"
require "rake"

require "rainbow"
Rainbow.enabled = false

Dir["spec/support/**/*.rb"].each { |f| require "./#{f}" }

RSpec.configure do |config|
  config.expose_dsl_globally = false
  config.include FixturesSupport
  config.include CaptureStd
  config.include Trees
  config.include KeysAndOccurrences
  config.include StoredTrees
  config.extend TestAppGroup

  # Many specs test the whitequark/parser scanner, which is deprecated. Specs of its warning clear the set.
  config.before do
    I18n::Tasks::Logging::DEPRECATED_METHODS_WARNED.merge(
      [I18n::Tasks::Scanners::RubyScanner::PARSER_SCANNER, "search.ast_matchers", "search.relative_roots", "i18n-tasks-skip-prism"]
    )
  end

  # CI sets translation API keys. A task or translator built with one prints it in #inspect, and so in any failure
  # message that inspects it, which ends up in the CI log and the uploaded test results. Only the examples that call
  # the real APIs, tagged :real_api, see the keys.
  config.around do |example|
    next example.call if example.metadata[:real_api]

    Secrets.without_translation_env { example.call }
  end
end
