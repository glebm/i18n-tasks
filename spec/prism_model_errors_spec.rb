# frozen_string_literal: true

require "spec_helper"

# https://github.com/glebm/i18n-tasks/issues/599
# https://github.com/glebm/i18n-tasks/issues/321
RSpec.describe "Prism scanner: model validation and error messages" do
  let(:task) { I18n::Tasks::BaseTask.new }
  let(:locale_data) { {} }

  around do |ex|
    TestCodebase.setup(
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

          validate :custom_checks

          def custom_checks
            errors.add(:base, :my_custom_error)
            self.errors.add(:subject, :invalid, message: :subject_custom)
            errors.add(:owner)
            errors.add(:base, "Literal text")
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
      "app/validators/email_validator.rb" => <<~RUBY,
        class EmailValidator < ActiveModel::EachValidator
          def validate_each(record, attribute, value)
            record.errors.add(attribute, :bad_email)
          end
        end
      RUBY
      "config/locales/en.yml" => {"en" => locale_data}.to_yaml
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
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
      "activerecord.errors.models.admin/note.attributes.body.too_spicy"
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
                "attributes" => {"subject" => {"subject_custom" => "custom"}},
                "unused_message" => "unused"
              },
              "location" => {"attributes" => {"base" => {"my_custom_error" => "custom"}}},
              "admin/note" => {"attributes" => {"body" => {"too_spicy" => "too spicy"}}}
            },
            "messages" => {"bad_format" => "bad format"}
          }
        }
      }
    end

    it "reports none of them as missing" do
      expect(task.missing_keys(types: [:used]).key_names).to be_empty
    end

    it "reports only the message no code uses as unused" do
      expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.activerecord.errors.models.user_mute.unused_message")
    end
  end

  context "when a message is not defined anywhere in the chain" do
    it "reports it as missing under the most specific key" do
      expect(task.missing_keys(types: [:used]).key_names).to include(
        "activerecord.errors.models.user_mute.attributes.base.my_custom_error"
      )
    end
  end
end
