# frozen_string_literal: true

require "fileutils"
require "yaml"
require_relative "capture_std"
require "i18n/tasks/commands"
require "i18n/tasks/cli"

module TestCodebase
  AT = "tmp/test_codebase"

  class << self
    include CaptureStd

    def i18n_task(*args)
      in_test_app_dir do
        ::I18n::Tasks::BaseTask.new(*args)
      end
    end

    def run_cmd(name, *args)
      capture_stdout do
        capture_stderr do
          in_test_app_dir do
            run_cli(name, *args)
          end
        end
      end
    end

    def run_cmd_capture_stdout_and_result(name, *args)
      result = nil
      out = capture_stdout do
        capture_stderr do
          in_test_app_dir do
            result = run_cli(name, *args)
          end
        end
      end
      [out, result]
    end

    def run_cmd_capture_stderr(name, *args)
      capture_stderr do
        capture_stdout do
          in_test_app_dir do
            run_cli(name, *args)
          end
        end
      end
    end

    def run_cli(name, *args)
      i18n_cli.run([name, *args])
    end

    def i18n_cli
      in_test_app_dir { ::I18n::Tasks::CLI.new }
    end

    def setup(files = {})
      FileUtils.mkdir_p AT
      in_test_app_dir do
        files.each do |path, content|
          FileUtils.mkdir_p File.dirname(path)
          File.write(path, content)
        end
      end
    end

    def teardown
      FileUtils.rm_rf AT
    end

    def rake_result(task, *args)
      in_test_app_dir do
        rake_task = Rake::Task[task]
        rake_task.reenable
        capture_stdout { rake_task.invoke(*args) }
      end
    end

    def in_test_app_dir?
      @in_dir
    end

    def in_test_app_dir(directory: AT)
      return yield if @in_dir

      begin
        pwd = Dir.pwd
        Dir.chdir directory
        @in_dir = true
        yield
      ensure
        Dir.chdir pwd
        @in_dir = false
      end
    end
  end
end

# Runs each example of the group in a fresh test app with the given files, e.g.
#
#   in_test_app("config/locales/en.yml" => {"en" => {"a" => "A"}}.to_yaml)
#
# Pass a block instead of the files when they depend on `let`s: it runs in the example.
# A group inside one that already has a test app cannot declare another: its files would be written over the outer
# app's, which would keep the files the inner group does not name.
module TestAppGroup
  def in_test_app(files = nil, &files_block)
    fail ArgumentError, "pass the files or a block, not both" if files && files_block
    fail ArgumentError, "#{description.inspect} is inside a group that already has a test app" if metadata[:in_test_app]

    metadata[:in_test_app] = true

    around do |example|
      # Also catches a nested group whose in_test_app ran before the outer group's
      fail "#{example.full_description.inspect} runs in two test apps" if TestCodebase.in_test_app_dir?

      TestCodebase.setup(files_block ? instance_exec(&files_block) : files || {})
      TestCodebase.in_test_app_dir { example.call }
    ensure
      TestCodebase.teardown
    end
  end
end
