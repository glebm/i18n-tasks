# frozen_string_literal: true

require "spec_helper"

# `missing` and `unused` follow the references of each locale, as I18n does
RSpec.describe "References in missing and unused" do
  include CaptureStd

  let(:task) { I18n::Tasks::BaseTask.new }
  let(:en) { {} }
  let(:de) { {} }
  let(:calls) { [] }
  let(:source) { {"app/models/a.rb" => calls.map { |key| "I18n.t(#{key.inspect})\n" }.join} }

  around do |example|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en de], "search" => {"paths" => ["app/"], "mode" => "rails"}}.to_yaml,
      "config/locales/en.yml" => {"en" => en}.to_yaml,
      "config/locales/de.yml" => {"de" => de}.to_yaml,
      **source
    )
    TestCodebase.in_test_app_dir { example.run }
  ensure
    TestCodebase.teardown
  end

  def missing(**options) = task.missing_locale_forest(**options).to_siblings.key_names(root: true)

  def unused = task.unused_locale_forest.to_siblings.key_names(root: true)

  def locale(name) = YAML.unsafe_load_file("config/locales/#{name}.yml")[name]

  def run(*args) = silence_stderr { capture_stdout { TestCodebase.run_cli(*args) } }

  shared_examples "changes nothing" do
    it "reports nothing, and add-missing and remove-unused keep the files" do
      expect(missing).to be_empty
      expect(unused).to be_empty
      run("add-missing")
      run("remove-unused", "-y")
      expect([locale("en"), locale("de")]).to eq [en, de]
    end
  end

  # Calls in Ruby list the keys that they may read, those in Slim do not
  {"app/models/a.rb" => "I18n.t(%p)\n", "app/views/a.html.slim" => "= t(%p)\n"}.each do |path, call|
    context "with calls in #{path}" do
      let(:source) { {path => calls.map { |key| format(call, key) }.join} }

      context "with a key below a reference" do
        let(:en) { {"alias" => :section, "section" => {"title" => "Title"}} }
        let(:de) { {"alias" => :section, "section" => {"title" => "Titel"}} }
        let(:calls) { %w[alias.title] }

        it_behaves_like "changes nothing"
      end

      context "with a chain of references" do
        let(:en) { {"link" => :"mid.title", "mid" => :section, "section" => {"title" => "Title"}} }
        let(:de) { {"link" => :mid, "mid" => :text, "text" => "Text"}.merge("section" => {"title" => "Titel"}) }
        let(:calls) { %w[link section.title] }

        it "uses all of it" do
          expect(unused).to be_empty
        end
      end

      context "with references that differ between the locales" do
        let(:en) { {"group" => :one, "one" => {"title" => "Title"}, "two" => {"title" => "Two"}} }
        let(:de) { {"group" => :two, "one" => {"title" => "Eins"}, "two" => {"title" => "Titel"}} }
        let(:calls) { %w[group.title] }

        it "uses the target of each locale in that locale" do
          expect(missing).to be_empty
          expect(unused).to contain_exactly("en.two.title", "de.one.title")
        end
      end

      context "with a section that contains references" do
        let(:en) { {"section" => {"title" => :target, "loop" => :section}, "target" => "Target"} }
        let(:de) { {"section" => {"title" => :target, "loop" => :section}, "target" => "Ziel"} }
        let(:calls) { %w[section] }

        it_behaves_like "changes nothing"

        it "can be listed with find" do
          expect(run("find")).to include("section")
        end
      end

      context "with a section that has a reference in the base locale only" do
        let(:en) { {"section" => {"x" => "X", "title" => :target}, "target" => "Target"} }
        let(:de) { {"section" => {"x" => "X"}, "target" => "Ziel"} }
        let(:calls) { %w[section] }

        it "keeps the locale's text for the target" do
          expect(unused).to be_empty
          expect(missing).to contain_exactly("de.section.title")
        end
      end

      context "with a section, with a reference in it, that only the base locale has" do
        let(:en) { {"section" => {"title" => :target}, "target" => "Target"} }
        let(:de) { {"target" => "Ziel"} }
        let(:calls) { %w[section] }

        it "keeps the locale's text for the target" do
          expect(unused).to be_empty
          expect(missing).to contain_exactly("de.section.title")
        end
      end

      context "with a section in one locale and a reference in the other" do
        let(:en) { {"link" => {"title" => "Title"}, "section" => {"title" => "Section"}} }
        let(:de) { {"link" => :section, "section" => {"title" => "Titel"}} }
        let(:calls) { %w[link.title section.title] }

        it_behaves_like "changes nothing"
      end

      context "with a reference that only the base locale has" do
        let(:en) { {"link" => :target, "target" => "Target"} }
        let(:de) { {"target" => "Ziel"} }
        let(:calls) { %w[link] }

        it "keeps the locale's text for the target" do
          expect(unused).to be_empty
          run("add-missing")
          expect(locale("de")).to eq("link" => :target, "target" => "Ziel")
        end
      end

      # The target is needed once `add-missing` copies the reference to the locale that lacks it
      context "with a reference in one locale and the text of its target only in the other" do
        let(:en) { {"link" => :target} }
        let(:de) { {"target" => "Ziel"} }
        let(:calls) { %w[link] }

        it "keeps the text" do
          expect(unused).to be_empty
          run("add-missing")
          expect(locale("de")).to include("link" => :target, "target" => "Ziel")
        end
      end

      context "with a chain of references that continues in the other locale" do
        let(:en) { {"link" => :"alias.title"} }
        let(:de) { {"alias" => :section, "section" => {"title" => "Titel"}} }
        let(:calls) { %w[link] }

        it "keeps the rest of the chain" do
          expect(unused).to be_empty
          run("add-missing")
          expect(locale("de")).to eq("link" => :"alias.title", "alias" => :section, "section" => {"title" => "Titel"})
        end
      end

      context "with references that lead from one locale to the other and back" do
        let(:en) { {"link" => :"alias.title"} }
        let(:de) { {"alias" => :"link.text", "text" => "Text"} }
        let(:calls) { %w[link] }

        it "stops following them" do
          expect(silence_stderr { unused }).to contain_exactly("de.text")
        end
      end

      context "with circular references" do
        let(:en) { {"a" => :b, "b" => :a} }
        let(:de) { {"a" => :b, "b" => :a} }
        let(:calls) { %w[a a.title] }

        it "warns, and leaves them alone" do
          expect(capture_stderr { expect(missing).to be_empty }).to include('The reference "a" in "de" leads to no key').once
          expect(silence_stderr { unused }).to be_empty
        end
      end
    end
  end

  context "with circular references in the base locale only" do
    let(:en) { {"a" => :b, "b" => :a} }
    let(:de) { {"x" => "X"} }
    let(:calls) { %w[a] }

    it "lists the call once" do
      forest = silence_stderr { task.missing_locale_forest(types: %i[used]).to_siblings }
      expect(forest.leaves.map { |node| [node.full_key(root: true), node.data[:occurrences].size] }).to eq [["de.a", 1], ["de.b", 1]]
    end
  end

  context "with a key that is used directly and as the first of several candidates" do
    let(:en) { {"attributes" => {"nick" => "Nickname"}} }
    let(:de) { {"attributes" => {"nick" => "Spitzname"}} }
    let(:calls) { %w[activerecord.attributes.user.nick] }

    before { File.write("app/models/user.rb", "class User < ApplicationRecord\n  def x = User.human_attribute_name(:nick)\nend\n") }

    it "reports the direct call, which has no text" do
      forest = task.missing_locale_forest.to_siblings
      expect(forest.key_names(root: true)).to contain_exactly(
        "en.activerecord.attributes.user.nick", "de.activerecord.attributes.user.nick"
      )
      expect(forest.get("en.activerecord.attributes.user.nick").data[:occurrences].map(&:path)).to eq ["app/models/a.rb"]
    end
  end

  context "with a plural group that is used with count: through a reference" do
    let(:en) { {"link" => :items, "items" => {"one" => "Item"}} }
    let(:de) { {"link" => :items, "items" => {"one" => "Teil"}} }

    before { File.write("app/models/b.rb", %(I18n.t("link", count: 2)\nI18n.t("items.one")\n)) }

    it "checks its plural forms" do
      expect(missing(types: %i[plural])).to contain_exactly("en.items", "de.items")
    end
  end
end
