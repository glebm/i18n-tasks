# frozen_string_literal: true

require "spec_helper"

# https://github.com/glebm/i18n-tasks/issues/599
# https://github.com/glebm/i18n-tasks/issues/321
RSpec.describe "Prism scanner: model validation and error messages" do
  let(:task) { I18n::Tasks::BaseTask.new }
  let(:locale_data) { {} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en],
        search: {paths: %w[app/], prism: "rails"}
      }.to_yaml,
      "app/models/location.rb" => <<~RUBY,
        class Location < ApplicationRecord
        end
      RUBY
      "app/models/user_mute.rb" => <<~RUBY,
        class UserMute < Location
          validates :subject, :owner, uniqueness: {scope: :owner_id, message: :is_already_muted}, presence: true
          validates_format_of :subject, with: /x/, message: :bad_format
          validates :literal, presence: {message: "is plain text"}
          validates :builtin, uniqueness: {message: :taken}
          validates :name, length: {minimum: 2, maximum: 5, too_short: :name_too_short, too_long: :name_too_long}
          validates_length_of :code, is: 4, wrong_length: :bad_code_length
          validates :password, confirmation: {message: :mismatch}
          validates_confirmation_of :email, message: :mismatch
          validates_associated :kids, message: :bad_kids
          Location.validates :other_class, presence: {message: :not_this_model}

          validate :custom_checks

          def custom_checks
            errors.add(:base, :my_custom_error)
            self.errors.add(:subject, :invalid, message: :subject_custom)
            errors.add(:owner)
            errors.add("tags[0]", :bad_tag)
            errors.add(:base, "Literal text")
            errors.add(:base, :"restrict_dependent_destroy.has_many")
            other.errors.add(:base, :someone_elses)
          end
        end
      RUBY
      "app/models/admin/note.rb" => <<~RUBY,
        module Admin
          class Note < ApplicationRecord
            def check
              errors.add(:body, :too_spicy)
            end
          end
        end
      RUBY
      "app/models/billing.rb" => <<~RUBY,
        module Admin::Billing
          class Invoice < ApplicationRecord
            validates :total, presence: {message: :required_total}
          end
        end
      RUBY
      "app/forms/signup_form.rb" => <<~RUBY,
        class SignupForm
          include ActiveModel::Model
          validates :email, presence: {message: :bad_domain}
        end
      RUBY
      "app/services/import_result.rb" => <<~RUBY,
        class ImportResult
          def fail!
            errors.add(:base, :bad_row)
          end
        end
      RUBY
      "app/validators/email_validator.rb" => <<~RUBY,
        class EmailValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            record.errors.add(attribute, :bad_email)
          end
        end
      RUBY
      "config/locales/en.yml" => {"en" => locale_data}.to_yaml
    }
  end

  def used_occurrence(key)
    node = task.used_tree.leaves.find { |leaf| leaf.full_key(root: false) == key }
    node&.data&.[](:occurrences)&.first
  end

  def used_keys
    task.used_tree.leaves.map { |leaf| leaf.full_key(root: false) }
  end

  it "scans symbol messages in validations and errors.add with Rails' lookup chain" do
    expect(used_keys).to contain_exactly(
      "activerecord.errors.models.user_mute.attributes.subject.is_already_muted",
      "activerecord.errors.models.user_mute.attributes.owner.is_already_muted",
      "activerecord.errors.models.user_mute.attributes.subject.bad_format",
      "activerecord.errors.models.user_mute.attributes.base.my_custom_error",
      "activerecord.errors.models.user_mute.attributes.subject.subject_custom",
      "activerecord.errors.models.user_mute.attributes.name.name_too_short",
      "activerecord.errors.models.user_mute.attributes.name.name_too_long",
      "activerecord.errors.models.user_mute.attributes.code.bad_code_length",
      "activerecord.errors.models.user_mute.attributes.password_confirmation.mismatch",
      "activerecord.errors.models.user_mute.attributes.email_confirmation.mismatch",
      "activerecord.errors.models.user_mute.attributes.kids.bad_kids",
      "activerecord.errors.models.user_mute.attributes.tags.bad_tag",
      "activerecord.errors.models.admin/note.attributes.body.too_spicy",
      "activerecord.errors.models.admin/billing/invoice.attributes.total.required_total"
    )

    expect(used_occurrence("activerecord.errors.models.user_mute.attributes.subject.is_already_muted").candidate_keys).to eq [
      "activerecord.errors.models.user_mute.attributes.subject.is_already_muted",
      "activerecord.errors.models.user_mute.is_already_muted",
      "activerecord.errors.models.location.attributes.subject.is_already_muted",
      "activerecord.errors.models.location.is_already_muted",
      "activerecord.errors.messages.is_already_muted",
      "errors.attributes.subject.is_already_muted",
      "errors.messages.is_already_muted"
    ]
  end

  context "when the messages are defined at different levels of the chain" do
    let(:locale_data) do
      {
        "activerecord" => {
          "errors" => {
            "models" => {
              "user_mute" => {
                "is_already_muted" => "is already muted",
                "attributes" => {
                  "subject" => {"subject_custom" => "custom"},
                  "name" => {"name_too_short" => "too short", "name_too_long" => "too long"},
                  "code" => {"bad_code_length" => "bad length"}
                },
                "unused_message" => "unused"
              },
              "location" => {"attributes" => {"base" => {"my_custom_error" => "custom"}}},
              "admin/note" => {"attributes" => {"body" => {"too_spicy" => "too spicy"}}},
              "admin/billing/invoice" => {"attributes" => {"total" => {"required_total" => "required"}}}
            },
            "messages" => {"bad_format" => "bad format", "mismatch" => "differs", "bad_kids" => "bad", "bad_tag" => "bad"}
          }
        }
      }
    end

    it "reports none of them as missing" do
      expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names).to be_empty
    end

    it "reports only the message no code uses as unused" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.activerecord.errors.models.user_mute.unused_message")
    end
  end

  context "when a message is not defined anywhere in the chain" do
    it "reports it as missing under the most specific key" do
      expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names).to include(
        "activerecord.errors.models.user_mute.attributes.base.my_custom_error"
      )
    end
  end
end
