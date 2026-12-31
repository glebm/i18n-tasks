# frozen_string_literal: true

require "spec_helper"

# Keys that the app uses and `remove-unused` would delete if the scanner missed them
RSpec.describe "Keys used in Ruby and ERB files" do
  let(:search) { {"mode" => "rails"} }
  let(:files) { {} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => search}.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => "A"}}.to_yaml
    }.merge(files)
  end

  def used_keys(**options)
    I18n::Tasks::BaseTask.new.used_key_tree(**options).key_names(root: true)
  end

  describe "i18n-tasks-use comments" do
    let(:files) do
      {
        "app/models/user.rb" => <<~RUBY,
          class User
            # i18n-tasks-use t('note.a') # let i18n-tasks know the key is used
            def a = 1
            # i18n-tasks-use t('several.a') t("several.b") t 'several.c' # and why
            def b = 1
            # i18n-tasks-use translate('several.d') t!('several.e') I18n.t('several.f')
            def d = 1
            def c
              # i18n-tasks-use t('last.a') t('last.b')
            end
          end
        RUBY
        "app/views/index.html.erb" => "<%# i18n-tasks-use t('erb.a') t('erb.b') # note %>",
        "app/models/dynamic.rb" => "# i18n-tasks-use t(\"dynamic.\#{x}.title\")\nfoo\n"
      }
    end

    it "reads each call, and a note after them" do
      expect(used_keys).to match_array(%w[note.a several.a several.b several.c several.d several.e several.f last.a last.b erb.a erb.b])
    end

    it "keeps the interpolation of a dynamic key" do
      expect(used_keys(strict: false)).to include("dynamic.\#{x}.title")
    end
  end

  describe "arguments of the calls with a Rails rule" do
    let(:files) do
      {
        "app/mailers/user_mailer.rb" => <<~RUBY,
          class UserMailer < ApplicationMailer
            def welcome = mail(from: t("mail.from")) { |format| format.text { t("mail.block") } }
            def bye = mail(subject: default_i18n_subject(name: t("mail.name")))
          end
        RUBY
        "app/models/user.rb" => <<~RUBY
          User.human_attribute_name(status, default: t("attribute.default"))
          User.model_name.human(default: t("model.default"))
        RUBY
      }
    end

    it "finds the keys used there" do
      expect(used_keys).to include("mail.from", "mail.block", "mail.name", "attribute.default", "model.default")
    end
  end

  describe "relative keys" do
    let(:files) do
      {
        "app/controllers/oauth_controller.rb" => "class OAuthController\n  def show = t('.title')\nend\n",
        "app/controllers/github/hooks_controller.rb" => "module GitHub\n  class HooksController\n    def show = t('.title')\n  end\nend\n",
        "app/mailers/notifier.rb" => "class Notifier < ActionMailer::Base\n  def hi = mail(to: t('.to'))\nend\n",
        "app/mailers/admin_notifier.rb" => "class AdminNotifier < Notifier\n  def hi = mail(subject: t('.title'))\nend\n"
      }
    end

    it "follow the file's name for acronyms, and the superclass or folder for mailers" do
      expect(used_keys).to match_array(
        %w[oauth.show.title github.hooks.show.title notifier.hi.to notifier.hi.subject admin_notifier.hi.title]
      )
    end

    # Rails looks up `o_auth` if the app sets the acronym for the autoloader only
    it "follow the class's name if the locale has that key" do
      File.write("config/locales/en.yml", {"en" => {"o_auth" => {"show" => {"title" => "T"}}}}.to_yaml)
      expect(I18n::Tasks::BaseTask.new.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
    end
  end

  describe "relative keys whose acronym only the autoloader may know" do
    let(:search) { {"mode" => "rails", "strict" => false} }
    let(:files) do
      {
        "app/controllers/oauth_controller.rb" => "class OAuthController\n  def show = [t('.title'), t(\".\#{x}.text\")]\nend\n",
        "config/locales/en.yml" => {
          "en" => {
            "oauth" => {"title" => "T"},
            "o_auth" => {"show" => {"title" => "T", "a" => {"text" => "T"}}, "b" => {"text" => "T"}, "dead" => "T"}
          }
        }.to_yaml
      }
    end

    it "count as used in both spellings, also dynamic ones" do
      expect(I18n::Tasks::BaseTask.new.unused_locale_forest.to_siblings.key_names(root: true)).to eq(%w[en.o_auth.dead])
    end
  end

  # Mailers and components look up one key, so each spelling has a single candidate
  describe "relative keys of mailers and components whose acronym only the autoloader may know" do
    let(:files) do
      {
        "app/mailers/oauth_mailer.rb" => "class OAuthMailer < ApplicationMailer\n  def hi = mail(subject: t('.title'))\nend\n",
        "app/components/oauth_component.rb" => "class OAuthComponent < ViewComponent::Base\n  def call = t('.title')\nend\n",
        "config/locales/en.yml" => {
          "en" => {"o_auth_mailer" => {"hi" => {"title" => "T"}}, "o_auth_component" => {"title" => "T", "dead" => "T"}}
        }.to_yaml
      }
    end

    it "count as used in the class's spelling" do
      expect(I18n::Tasks::BaseTask.new.unused_locale_forest.to_siblings.key_names(root: true)).to eq(%w[en.o_auth_component.dead])
    end
  end

  describe "human on other receivers than model_name" do
    let(:files) { {"app/models/user.rb" => "'x'.human\n[1].human\n(a || b).human\ndef f(model_name) = model_name.human\nt('k')\n"} }

    it "does not stop the scan" do
      expect(used_keys).to eq(%w[k])
    end
  end
end
