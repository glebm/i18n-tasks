# frozen_string_literal: true

# Golden files: the expected output of a command, kept in spec/golden/. Run with UPDATE_GOLDEN=1 to write them from
# the current output, then read the diff before committing it.
module Golden
  ROOT = File.expand_path("../golden", __dir__)

  module_function

  def update?
    ENV["UPDATE_GOLDEN"] == "1"
  end

  def path(name)
    File.join(ROOT, "#{name}.txt")
  end

  # @return [Hash{String => String}] the files of the app under spec/golden/<name>, by path relative to it
  def app_files(name)
    dir = File.join(ROOT, name)
    Dir.glob("**/*", base: dir).sort.each_with_object({}) do |rel, files|
      full = File.join(dir, rel)
      files[rel] = File.read(full, encoding: "UTF-8") if File.file?(full)
    end
  end
end

RSpec::Matchers.define :match_golden do |name|
  match do |actual|
    path = Golden.path(name)
    if Golden.update?
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, actual)
    end
    @expected_text = File.exist?(path) ? File.read(path, encoding: "UTF-8") : nil
    actual == @expected_text
  end

  diffable

  def expected
    @expected_text
  end

  failure_message do |actual|
    if @expected_text.nil?
      "#{Golden.path(name)} does not exist. Run with UPDATE_GOLDEN=1 to write it."
    else
      "#{Golden.path(name)} does not match the output. If the change is meant, run with UPDATE_GOLDEN=1 and " \
        "read the diff.\n\nActual:\n#{actual}"
    end
  end
end
