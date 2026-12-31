# frozen_string_literal: true

require "spec_helper"

RSpec.describe "remove-unused confirmation" do
  include CaptureStd

  in_test_app(
    "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de fr], "search" => {"mode" => "rails"}}.to_yaml,
    "config/locales/en.yml" => {"en" => {"used" => "U", "a.b" => "dotted"}}.to_yaml,
    "config/locales/de.yml" => {"de" => {"used" => "U", "other" => "O"}}.to_yaml,
    "config/locales/fr.yml" => {"fr" => {"used" => "U"}}.to_yaml,
    "app/a.rb" => %(t("used"))
  )

  around do |ex|
    confirm = ENV.delete("CONFIRM")
    ex.call
  ensure
    ENV["CONFIRM"] = confirm if confirm
  end

  it "counts the unused keys matching the pattern and names only the locales that have some" do
    commands = I18n::Tasks::Commands.new(I18n::Tasks::BaseTask.new)
    question = nil
    allow(commands).to receive(:agree) { |msg| (question = msg) && false }
    capture_stderr { capture_stdout { expect { commands.remove_unused(pattern: "{a.b,other}") }.to raise_error(SystemExit) } }
    expect(Rainbow.uncolor(question)).to start_with(I18n.t("i18n_tasks.remove_unused.confirm", count: 2, locales: "de, en"))
  end
end
