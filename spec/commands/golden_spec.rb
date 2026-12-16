# frozen_string_literal: true

require "spec_helper"

# Runs each command on the app in spec/golden/app and compares what it prints and the files it changes with
# spec/golden/commands/<name>.txt. Run with UPDATE_GOLDEN=1 to write those files, and read the diff: AGENTS.md asks
# for any change to command output to go to the maintainer.
#
# The golden files record the current output, not the intended one. Fixing one of these changes its file on purpose:
# - remove-unused: with the default format, prints the same table twice: the keys it is about to remove (before the
#   confirmation, skipped by -y), then the keys it removed (in the -f format).
# - add-missing -v with %{value}: a key used with a hash `default:` (`t("x", default: {one: "One", other: "Other"})`)
#   gets the pattern twice in the other locales, e.g. `TODO TODO `. Not recorded; the app has no hash default.
# - tree-mv: `-a en fr` matches the locale root itself and moves `en` under `en.fr`. Not recorded; the cases use
#   `en.b en.z` and `-a b z`.
#
# Other specs register scanners, AST matchers and commands globally, which changes the output of `config` and the
# list of commands. The suite runs in defined order, so these run first; in random order they can fail.
RSpec.describe "Command output" do
  include CaptureStd

  in_test_app(Golden.app_files("app"))

  # The commands read these, e.g. `config` prints the translation keys, and CI sets GOOGLE_TRANSLATE_API_KEY. A key
  # in a failure message would end up in the CI log and the uploaded test results.
  env = %w[CONFIRM I18N_TASKS_COLOR DEEPL_AUTH_KEY DEEPL_HOST DEEPL_VERSION GOOGLE_TRANSLATE_API_KEY OPENAI_API_KEY OPENAI_MODEL
    WATSONX_API_KEY WATSONX_MODEL WATSONX_PROJECT_ID YANDEX_API_KEY]
  # Never let a key from the environment reach a failure message or a golden file, cleared or not
  secret_values = ENV.select { |name, _| name.match?(/KEY|TOKEN|SECRET|PASSWORD/) }.values.reject { |v| v.size < 8 }
    .sort_by { |v| -v.size }
  let(:secrets) { secret_values }

  around do |example|
    saved = env.to_h { |name| [name, ENV.delete(name)] }
    # VERBOSE is read when the gem loads
    verbose = I18n::Tasks.verbose?
    I18n::Tasks.verbose = false
    example.call
  ensure
    I18n::Tasks.verbose = verbose
    saved&.each { |name, value| value ? ENV[name] = value : ENV.delete(name) }
  end

  before do
    fail "UPDATE_GOLDEN is set on CI, where it would make every case pass" if Golden.update? && ENV["CI"]
  end

  tree = <<~YAML
    en:
      a: A
      b:
        c: C
    de:
      a: DE A
      b:
        c: DE C
  YAML
  other_tree = <<~YAML
    en:
      b:
        c: C2
      d: D
  YAML

  cases = {
    "health" => %w[health],
    "missing" => %w[missing],
    "missing-yaml" => %w[missing -fyaml],
    "missing-de-diff" => %w[missing -l de -t diff],
    "unused" => %w[unused],
    "unused-non-strict" => %w[unused --no-strict],
    "find" => %w[find],
    "find-pattern" => %w[find users.*],
    "eq-base" => %w[eq-base],
    "check-consistent-interpolations" => %w[check-consistent-interpolations],
    "check-reserved-interpolations" => %w[check-reserved-interpolations],
    "check-normalized" => %w[check-normalized],
    "data" => %w[data],
    "data-de-json" => %w[data -l de -fjson],
    "config" => %w[config],
    "add-missing" => %w[add-missing],
    "add-missing-value" => ["add-missing", "-v", "TODO %{value}"],
    "remove-unused" => %w[remove-unused -y],
    "prune" => %w[prune --confirm],
    "normalize" => %w[normalize],
    "mv" => %w[mv users.index users.list],
    "cp" => %w[cp greeting welcome],
    "rm" => %w[rm unused],
    "data-merge" => ["data-merge", "--nostdin", "de:\n  new: Neu\n"],
    "data-write" => ["data-write", "--nostdin", "de:\n  only_de: Ersetzt\n"],
    "data-remove" => ["data-remove", "--nostdin", "de:\n  only_de: x\n"],
    "tree-merge" => ["tree-merge", "--nostdin", tree, other_tree],
    "tree-filter" => ["tree-filter", "-p", "b.*", tree],
    "tree-mv" => ["tree-mv", "en.b", "en.z", tree],
    "tree-mv-all-locales" => ["tree-mv", "-a", "b", "z", tree],
    "tree-subtract" => ["tree-subtract", "--nostdin", tree, other_tree],
    "tree-set-value" => ["tree-set-value", "-v", "X", "-p", "b.*", tree],
    "tree-convert" => ["tree-convert", "-f", "yaml", "-t", "keys", tree],
    "check-prism" => %w[check-prism --prism_mode rails]
  }

  cases.each do |name, argv|
    it "#{argv.first} (#{name})" do
      expect(command_transcript(argv)).to match_golden("commands/#{name}")
    end
  end

  it "has a golden file for each case and no other" do
    files = Dir.glob("commands/*.txt", base: Golden::ROOT).map { |path| path.delete_prefix("commands/").delete_suffix(".txt") }
    expect(files).to match_array(cases.keys)
  end

  # The translation commands call a translation service (see spec/translators/), and the other two print a path on
  # this machine or open a console.
  it "covers every other command" do
    expect(TestCodebase.i18n_cli.commands.keys - cases.values.map(&:first))
      .to contain_exactly("translate-missing", "tree-translate", "gem-path", "irb")
  end

  # The command line, its exit status, what it prints, and each file it adds, changes or removes. Not the Ruby value
  # the command returns, which is internal.
  def command_transcript(argv)
    before = app_files
    result = nil
    err = nil
    out = capture_stdout do
      err = capture_stderr do
        result = (TestCodebase.run_cli(*argv) == :exit1) ? "exit 1" : "exit 0"
      rescue I18n::Tasks::CommandError => e
        result = "CommandError: #{e.message}"
      end
    end
    after = app_files
    changed = (before.keys | after.keys).sort.reject { |path| before[path] == after[path] }
    [
      "$ i18n-tasks #{argv.map { |arg| arg.include?("\n") ? "<#{arg.lines.size} lines>" : arg }.join(" ")}",
      "--- #{result}",
      "--- stdout", strip_trailing_spaces(out.dup.force_encoding("UTF-8")),
      "--- stderr", strip_trailing_spaces(err.dup.force_encoding("UTF-8")),
      *changed.flat_map { |path| after.key?(path) ? ["--- #{path}", after[path]] : ["--- removed #{path}"] }
    ].join("\n").then { |text| normalize(text) }
  end

  # Takes out what changes between runs and machines: the app's directory, the gem's version and the time. The app
  # has no plural group that a table prints as a Hash, as Ruby 3.4 changed how Hash#inspect spaces `=>`.
  def normalize(text)
    text = secrets.reduce(text) { |result, secret| result.gsub(secret, "<secret>") }
    text.gsub(Dir.pwd, "<app>").gsub(I18n::Tasks::VERSION, "<version>")
      .gsub(/^Generated at: .*$/, "Generated at: <time>")
  end

  # Only for what the commands print, where tables pad their last column. Written files keep theirs.
  def strip_trailing_spaces(text)
    text.gsub(/ +$/, "")
  end

  def app_files
    Dir.glob("**/*").sort.each_with_object({}) { |path, files| files[path] = File.read(path, encoding: "UTF-8") if File.file?(path) }
  end
end
