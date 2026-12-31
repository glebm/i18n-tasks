# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Commands with relative keys that cannot be resolved" do
  delegate :run_cmd_capture_stderr, :run_cmd_capture_stdout_and_result, to: :TestCodebase

  let(:search) { {"mode" => "rails"} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => search}.to_yaml,
      "config/locales/en.yml" => {"en" => {"x" => {"a" => "A"}}}.to_yaml,
      "app/helpers/a_helper.rb" => source
    }
  end

  describe "unused with strict: false" do
    let(:search) { {"mode" => "rails", "strict" => false} }
    let(:source) { (1..6).map { |i| "t('.k#{i}')\n" }.join }

    it "warns once, with the first five, though it scans the source twice" do
      stderr = run_cmd_capture_stderr("unused")
      expect(stderr.scan("Could not resolve 6 relative keys.").size).to eq(1)
      expect(stderr.scan(/^  .+$/)).to eq([*(1..5).map { |i| "  app/helpers/a_helper.rb:#{i} .k#{i}" }, "  and 1 more"])
    end
  end

  describe "missing" do
    let(:source) { "t('.a')\n" }

    it "warns about a single key" do
      expect(run_cmd_capture_stderr("missing")).to include("Could not resolve 1 relative key.")
        .and include("  app/helpers/a_helper.rb:1 .a\n")
    end
  end

  describe "health" do
    let(:source) { "t('x.a')\n#{(1..7).map { |i| "t('.k#{i}')\n" }.join}" }

    it "fails and lists every key, without the warning" do
      stderr = run_cmd_capture_stderr("health")
      expect(stderr.scan("Could not resolve 7 relative keys.").size).to eq(1)
      expect(stderr.scan(/^  \S+:\d+ (\S+)$/).flatten).to eq((1..7).map { |i| ".k#{i}" })
      expect(stderr).not_to include("[WARN]")
      expect(run_cmd_capture_stdout_and_result("health").last).to eq(:exit1)
    end

    context "when a comment names the key" do
      let(:source) { "# i18n-tasks-use t('x.a')\nt('.a')\n" }

      it "passes" do
        expect(run_cmd_capture_stderr("health")).not_to include("Could not resolve")
        expect(run_cmd_capture_stdout_and_result("health").last).to be_nil
      end
    end
  end
end
