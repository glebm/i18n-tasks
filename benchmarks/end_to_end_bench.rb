# frozen_string_literal: true

# End-to-end benchmarks for the full i18n-tasks pipeline.
#
# These measure the complete workflows that users actually run:
#   - missing_keys: find translations present in base locale but missing elsewhere
#   - unused_keys:  find keys defined in locale files but not used in source
#   - used_tree:    scan all source files and build the usage tree
#
# These are the most important benchmarks for catching regressions — any change
# to the scanner, data layer, or tree operations will show up here.
#
# Usage:
#   bundle exec ruby benchmarks/end_to_end_bench.rb
#   bundle exec ruby benchmarks/end_to_end_bench.rb --save    # save as new baseline
#   bundle exec ruby benchmarks/end_to_end_bench.rb --compare # compare against baseline
#   bundle exec ruby benchmarks/end_to_end_bench.rb --memory  # include memory profiles

require_relative "bench_helper"

SAVE_RESULTS = ARGV.include?("--save")
COMPARE_RESULTS = ARGV.include?("--compare")
MEMORY_PROFILE = ARGV.include?("--memory")

all_suites = []

# ---------------------------------------------------------------------------
# Benchmark each pipeline operation across all scales
# ---------------------------------------------------------------------------

[:small, :medium, :large].each do |scale|
  dir = BenchmarkFixtures.generate(scale)

  BenchHelper.header("End-to-end pipeline — #{scale} fixture")

  suite = Benchmark.ips do |x|
    x.config(warmup: 2, time: 15)

    x.report("used_tree     (#{scale})") do
      Dir.chdir(dir) do
        task = I18n::Tasks::BaseTask.new(config_file: File.join(dir, "config", "i18n-tasks.yml"))
        task.used_tree
      end
    end

    x.report("missing_keys  (#{scale})") do
      Dir.chdir(dir) do
        task = I18n::Tasks::BaseTask.new(config_file: File.join(dir, "config", "i18n-tasks.yml"))
        task.missing_keys
      end
    end

    x.report("unused_keys   (#{scale})") do
      Dir.chdir(dir) do
        task = I18n::Tasks::BaseTask.new(config_file: File.join(dir, "config", "i18n-tasks.yml"))
        task.unused_keys
      end
    end

    x.compare!
  end

  all_suites << [suite, "end_to_end/#{scale}"]
end

# ---------------------------------------------------------------------------
# Memory profiling on the most realistic scale (medium, opt-in via --memory)
# ---------------------------------------------------------------------------

if MEMORY_PROFILE
  dir = BenchmarkFixtures.generate(:medium)

  BenchHelper.header("Memory profile — missing_keys (medium)")
  MemoryProfiler.report do
    Dir.chdir(dir) do
      task = I18n::Tasks::BaseTask.new(config_file: File.join(dir, "config", "i18n-tasks.yml"))
      task.missing_keys
    end
  end.pretty_print(scale_bytes: true, detailed_report: false)

  BenchHelper.header("Memory profile — unused_keys (medium)")
  MemoryProfiler.report do
    Dir.chdir(dir) do
      task = I18n::Tasks::BaseTask.new(config_file: File.join(dir, "config", "i18n-tasks.yml"))
      task.unused_keys
    end
  end.pretty_print(scale_bytes: true, detailed_report: false)
end

# ---------------------------------------------------------------------------
# Save / compare results
# ---------------------------------------------------------------------------

passed = true
all_suites.each do |(suite, label)|
  BenchHelper.save_results(suite, label) if SAVE_RESULTS
  passed = false if COMPARE_RESULTS && !BenchHelper.compare_baseline(suite, label)
end

exit(1) if COMPARE_RESULTS && !passed
