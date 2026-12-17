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

    it "matches a scope in a JavaScript options object" do
      stub_source scanner, 'I18n.t("name", { scope: "user" })'
      expect(scanner.keys.map(&:key)).to eq(["user.name"])

      stub_source scanner, "I18n.t('name', {scope: ['a', 'b']})"
      expect(scanner.keys.map(&:key)).to eq(["a.b.name"])

      # Pins current behaviour: an options object without a leading scope gives the bare key.
      stub_source scanner, "I18n.t('name', { defaultValue: 'x' })"
      expect(scanner.keys.map(&:key)).to eq(["name"])
    end

    # Pins current behaviour: the README's `search.translate_call` example for i18n-js.
    it "finds i18n-js calls with the translate_call from the README" do
      readme = File.read(File.expand_path("../../README.md", __dir__), encoding: "UTF-8")
      translate_call = readme[/^  translate_call: (.+)$/, 1]
      scanner = I18n::Tasks::Scanners::PatternWithScopeScanner.new(config: {translate_call: translate_call})
      stub_source scanner, <<~JS
        i18n.t("a"); i18n.translate("b"); window.I18n.t("c"); i18n.t("name", { scope: "user" });
        myI18n.t("x"); my_i18n.t("y"); foo.t("z");
      JS
      expect(scanner.keys.map(&:key)).to eq(%w[a b c user.name])
    end

    it "matches nested calls" do
      stub_source scanner, "= t :key, scope: :a, name: t(:key, scope: :b)"
      expect(scanner.keys.map(&:key)).to eq(%w[a.key b.key])

      stub_source scanner, "= t :key, scope: [:a, :a], name: t(:key, scope: :b)"
      expect(scanner.keys.map(&:key)).to eq(%w[a.a.key b.key])
    end
  end
end
