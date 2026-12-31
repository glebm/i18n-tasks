# frozen_string_literal: true

require "spec_helper"
require "tempfile"

RSpec.describe "I18n::Tasks::Scanners::RubyScanner" do
  describe "#scan_file" do
    subject do
      I18n::Tasks::Scanners::RubyScanner.new.send(:scan_file, tempfile.path)
    end

    let(:tempfile) do
      tempfile = Tempfile.new
      tempfile.write(source)
      tempfile.flush
      tempfile
    end

    context "when source contains I18n.t calls" do
      let(:source) do
        <<~RUBY
          I18n.t("foo")
        RUBY
      end

      it { is_expected.to be_present }
    end

    context "when source contains ::I18n.t calls" do
      let(:source) do
        <<~RUBY
          ::I18n.t("foo")
        RUBY
      end

      it { is_expected.to be_present }
    end
  end

  describe "#keys, with files scanned after the others for the superclasses of their models" do
    in_test_app(
      "app/models/animal.rb" => <<~RUBY,
        class Animal < Being
          validates :name, format: {with: /a/, message: :odd_name}
          def label = t(".label")
        end
      RUBY
      "app/models/being.rb" => "class Being < ApplicationRecord\nend\n",
      "app/services/greeter.rb" => "class Greeter\n  def call = [t('.hello'), I18n.t('hello')]\nend\n"
    )

    let(:scanner_class) { I18n::Tasks::Scanners::RubyScanner }
    let(:config) { {paths: ["app/"], only: ["*.rb"], mode: "rails", strict: true} }
    let(:scanner) { scanner_class.new(config:) }

    it "takes the superclasses from files that the scanner does not read" do
      config[:only] = ["*/animal.rb"]

      expect(scanner.keys.map(&:key)).to eq(%w[activerecord.errors.models.animal.attributes.name.odd_name])
    end

    it "keeps the unresolved relative keys in the order of the files" do
      scanner.keys

      expect(scanner.unresolved_relative_keys.map(&:key)).to eq(%w[.label .hello])
    end

    context "when a subclass reports its keys under another path" do
      let(:scanner_class) do
        Class.new(super()) do
          def process_prism_results(path, ...) = super("./#{path}", ...)
        end
      end

      it "keeps the unresolved relative keys" do
        scanner.keys

        expect(scanner.unresolved_relative_keys.map(&:key)).to contain_exactly(".label", ".hello")
      end
    end

    context "when a subclass skips and reorders files" do
      let(:scanner_class) do
        Class.new(super()) do
          def traverse_files(&) = find_files.reverse.reject { |path| path.end_with?("greeter.rb") }.map(&)
        end
      end

      it "scans only the files that the subclass traverses" do
        expect(scanner.keys.map(&:key)).to eq(%w[activerecord.errors.models.animal.attributes.name.odd_name])
      end
    end
  end
end
