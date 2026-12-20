# frozen_string_literal: true

require "spec_helper"

RSpec.describe "PatternWithScopeScanner" do
  def stub_source(scanner, source)
    allow(scanner).to receive(:traverse_files) { |&block| [block.call("test")] }
    allow(scanner).to receive(:read_file) { source }
  end

  describe "match_to_key" do
    let(:scanner) do
      I18n::Tasks::Scanners::PatternWithScopeScanner.new
    end

    it "matches a literal scope" do
      stub_source scanner, '= t :key, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])

      stub_source scanner, "= t :key, scope: :scope"
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])

      stub_source scanner, "= t :key, :scope => :scope"
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])

      stub_source scanner, '= t :key, :scope => :scope, default: "Default"'
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])
    end

    # rubocop:disable Lint/InterpolationCheck
    it "matches a literal scope with a variable" do
      stub_source scanner, '= t key, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(['scope.#{key}'])
    end

    it "matches a literal scope with an instance variable" do
      stub_source scanner, '= t @key, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(['scope.#{@key}'])

      stub_source scanner, '= t @key.m, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(['scope.#{@key.m}'])
    end
    # rubocop:enable Lint/InterpolationCheck

    it "matches an array of literals scope" do
      stub_source scanner, "= t :key, :scope => [:a, :b]"
      expect(scanner.keys.map(&:key)).to eq(["a.b.key"])
    end

    it "does not match anything else" do
      stub_source scanner, "= t :key, scope: a"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: []"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: [a]"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: [:x, [:y]]"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: (a)"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t key, scope: (a)"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t key"
      expect(scanner.keys.map(&:key)).to eq([])
    end

    it "matches only the scope argument" do
      stub_source scanner, "= t :key, :scope => [:a, :b] :c"
      expect(scanner.keys.map(&:key)).to eq(["a.b.key"])

      stub_source scanner, "= t :key, :scope => [:a, :b], :c"
      expect(scanner.keys.map(&:key)).to eq(["a.b.key"])
    end

    it "matches a scope before a closing brace" do
      stub_source scanner, "- items.each { |x| t :name, scope: :a }"
      expect(scanner.keys.map(&:key)).to eq(["a.name"])

      stub_source scanner, '%p Hi #{t :name, scope: :a}' # rubocop:disable Lint/InterpolationCheck
      expect(scanner.keys.map(&:key)).to eq(["a.name"])
    end

    it "finds a translate call inside a scope" do
      stub_source scanner, "= t 'x.a', scope: t('y.b')"
      expect(scanner.keys.map(&:key)).to eq(["y.b"])
    end

    it "matches a scope followed by a carriage return or a tab" do
      ["= t :a, scope: :b\r\n", "= t :a, scope: :b\t\n"].each do |source|
        stub_source scanner, source
        expect(scanner.keys.map(&:key)).to eq(["b.a"]), source.inspect
      end
    end

    # Pins current behaviour: a scope in a JavaScript options object is not read, as i18next and vue-i18n read it as
    # an interpolation variable.
    it "gives the bare key for a scope in an options object" do
      stub_source scanner, 'I18n.t("k.name", { scope: "user" }); $t("k.perm", { scope: t("k.inner") })'
      expect(scanner.keys.map(&:key)).to eq(%w[k.name k.perm k.inner])
    end

    it "matches nested calls" do
      stub_source scanner, "= t :key, scope: :a, name: t(:key, scope: :b)"
      expect(scanner.keys.map(&:key)).to eq(%w[a.key b.key])

      stub_source scanner, "= t :key, scope: [:a, :a], name: t(:key, scope: :b)"
      expect(scanner.keys.map(&:key)).to eq(%w[a.a.key b.key])
    end
  end
end
