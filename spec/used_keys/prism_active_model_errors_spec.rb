# frozen_string_literal: true

require "spec_helper"

# https://github.com/glebm/i18n-tasks/issues/738
RSpec.describe "Prism scanner: error messages of Active Model classes" do
  let(:task) { I18n::Tasks::BaseTask.new }
  let(:locale_data) { {} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en],
        search: {paths: %w[app/], mode: "rails"}
      }.to_yaml,
      "app/forms/application_form.rb" => <<~RUBY,
        class ApplicationForm
          include ActiveModel::Model
        end
      RUBY
      "app/forms/signup_form.rb" => <<~RUBY,
        class SignupForm < ApplicationForm
          validates :email, presence: true, format: {with: /@/, message: :bad_domain}

          def save
            errors.add(:base, :closed)
            user.errors.add(:base, :other_object)
          end
        end
      RUBY
      "app/forms/admin/signup_form.rb" => <<~RUBY,
        module Admin
          class SignupForm < ::SignupForm
          end
        end
      RUBY
      "app/forms/legacy_form.rb" => <<~RUBY,
        class LegacyForm < ApplicationForm
          class << self
            def i18n_scope
              :activerecord
            end
          end

          validates_presence_of :name, message: :nameless
        end
      RUBY
      "app/forms/legacy_child_form.rb" => <<~RUBY,
        class LegacyChildForm < LegacyForm
          def self.i18n_scope = "forms"

          validate { errors.add(:base, :childish) }
        end
      RUBY
      "app/forms/dynamic_forms.rb" => <<~RUBY,
        class RenamedForm
          include ActiveModel::Model
          def self.model_name = ActiveModel::Name.new(self, nil, "User")
          validates :name, presence: {message: :skipped}
        end

        class RenamedChildForm < RenamedForm
          validates :name, presence: {message: :skipped}
        end

        class DynamicScopeForm < ApplicationForm
          def self.i18n_scope = Current.scope
          validates :name, presence: {message: :skipped}
        end

        class DelegatedForm < ApplicationForm
          delegate :name, :errors, to: :user
          validates :name, presence: {message: :skipped}
        end

        class WrappedForm < ApplicationForm
          validates :name, presence: {message: :skipped}
          def errors = user.errors
        end

        class PrivateErrorsForm < ApplicationForm
          validates :name, presence: {message: :skipped}
          private def errors = user.errors
        end

        class DelegatedNameForm < ApplicationForm
          class << self
            delegate :model_name, to: :User
          end
          validates :name, presence: {message: :skipped}
        end

        class ForwardedForm < ApplicationForm
          def_delegators :user, "errors"
          validates :name, presence: {message: :skipped}
        end

        class PrefixedForm < ApplicationForm
          delegate :errors, to: :user, prefix: true
          validates :name, presence: {message: :own_errors}
        end

        # The superclass is not in the search paths, and may have its own `model_name`
        class EngineForm < ::ModelContract
          include ActiveModel::Validations
          validates :name, presence: {message: :skipped}
        end
      RUBY
      "app/services/import.rb" => <<~RUBY,
        class Import
          def call
            errors.add(:base, :not_a_model)
          end
        end
      RUBY
      "config/locales/en.yml" => {"en" => locale_data}.to_yaml
    }
  end

  def candidates
    task.used_tree.leaves.to_h { |leaf| [leaf.full_key(root: false), leaf.data[:occurrences].first.candidate_keys] }
  end

  it "looks them up like ActiveModel::Error, and skips classes that decide the lookup when the app runs" do
    expect(candidates.keys).to contain_exactly(
      "activemodel.errors.models.signup_form.attributes.email.bad_domain",
      "activemodel.errors.models.signup_form.attributes.base.closed",
      "activerecord.errors.models.legacy_form.attributes.name.nameless",
      "forms.errors.models.legacy_child_form.attributes.base.childish",
      "activemodel.errors.models.prefixed_form.attributes.name.own_errors"
    )
    expect(candidates["activemodel.errors.models.signup_form.attributes.email.bad_domain"]).to eq %w[
      activemodel.errors.models.signup_form.attributes.email.bad_domain
      activemodel.errors.models.signup_form.bad_domain
      activemodel.errors.models.application_form.attributes.email.bad_domain
      activemodel.errors.models.application_form.bad_domain
      activemodel.errors.messages.bad_domain
      errors.attributes.email.bad_domain
      errors.messages.bad_domain
      activemodel.errors.models.admin/signup_form.attributes.email.bad_domain
      activemodel.errors.models.admin/signup_form.bad_domain
    ]
  end

  context "when a subclass has its own i18n_scope" do
    let(:locale_data) do
      {
        "forms" => {"errors" => {"models" => {"legacy_child_form" => {"nameless" => "child", "childish" => "childish"}}}},
        "activerecord" => {"errors" => {"models" => {"legacy_form" => {"nameless" => "parent"}, "signup_form" => {"closed" => "wrong scope"}}}},
        "activemodel" => {
          "errors" => {
            "models" => {
              "legacy_form" => {"nameless" => "wrong scope"},
              "admin/signup_form" => {"bad_domain" => "admin"},
              "application_form" => {"bad_domain" => "shared"}
            },
            "messages" => {"closed" => "closed", "own_errors" => "own"}
          }
        }
      }
    end

    it "counts the text that each class shows as used" do
      expect(task.unused_locale_forest.to_siblings.key_names).to contain_exactly(
        "activemodel.errors.models.legacy_form.nameless",
        "activerecord.errors.models.signup_form.closed"
      )
      expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names).to be_empty
    end
  end

  it "reports a message found nowhere as missing under the most specific key" do
    expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names).to contain_exactly(
      "activemodel.errors.models.signup_form.attributes.email.bad_domain",
      "activemodel.errors.models.signup_form.attributes.base.closed",
      "activerecord.errors.models.legacy_form.attributes.name.nameless",
      "forms.errors.models.legacy_child_form.attributes.base.childish",
      "activemodel.errors.models.prefixed_form.attributes.name.own_errors"
    )
  end
end
