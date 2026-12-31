# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Prism scanner: texts that override Rails' own error messages" do
  let(:task) { I18n::Tasks::BaseTask.new }
  let(:model) { "" }
  let(:other_models) { "" }
  # The attributes of the model, each with the error types that have a text
  let(:texts) { {} }
  let(:model_texts) { {} }
  let(:locale_data) do
    attributes = texts.transform_values { |types| types.to_h { |type| [type, "text"] } }
    {"activerecord" => {"errors" => {"models" => {"user" => {"attributes" => attributes}.merge(model_texts)}}}}
  end

  in_test_app do
    {
      "config/i18n-tasks.yml" => {base_locale: "en", locales: %w[en], search: {paths: %w[app/], mode: "rails"}}.to_yaml,
      "app/models/user.rb" => "class User < ApplicationRecord\n#{model}\nend\n#{other_models}",
      "config/locales/en.yml" => {"en" => locale_data}.to_yaml
    }
  end

  def unused
    task.unused_locale_forest.to_siblings.key_names.map { |key| key.delete_prefix("activerecord.errors.models.user.").delete_prefix("attributes.") }
  end

  def missing
    task.missing_locale_forest(types: [:used]).to_siblings.key_names
  end

  # Each call, and the types it may add to each attribute. Every attribute has a text for every type.
  {
    "validates :a, presence: true" => {a: %w[blank]},
    "validates :a, :b, presence: true, uniqueness: {scope: :c}" => {a: %w[blank taken], b: %w[blank taken]},
    "validates! :a, absence: true, acceptance: true" => {a: %w[present accepted]},
    "validates :a, exclusion: %w[x], inclusion: {in: %w[y]}, format: /x/" => {a: %w[exclusion inclusion invalid]},
    "validates :a, presence: false, uniqueness: nil" => {},
    "validates :a, confirmation: true" => {a_confirmation: %w[confirmation]},
    "validates :a, length: {minimum: 2}" => {a: %w[too_short]},
    "validates :a, length: {maximum: 2, allow_blank: true}" => {a: %w[too_long]},
    "validates :a, length: {maximum: 2, allow_blank: false}" => {a: %w[too_long too_short]},
    "validates :a, length: {maximum: 2}, allow_blank: false" => {a: %w[too_long too_short]},
    "validates :a, length: {maximum: 2, allow_blank: true}, allow_blank: false" => {a: %w[too_long]},
    "validates :a, length: {is: 2}" => {a: %w[wrong_length]},
    "validates :a, length: {in: 2..3}" => {a: %w[too_long too_short]},
    "validates :a, length: 2..3" => {a: %w[too_long too_short]},
    "validates :a, length: LIMITS" => {a: %w[too_long too_short wrong_length]},
    "validates :a, length: {**limits}" => {a: %w[too_long too_short wrong_length]},
    "validates :a, numericality: true" => {a: %w[not_a_number]},
    "validates :a, numericality: {only_integer: true, greater_than: 1, odd: true}" => {a: %w[not_a_number not_an_integer greater_than odd]},
    "validates :a, comparison: {less_than: :b}" => {a: %w[blank less_than]},
    "validates_presence_of :a, :b" => {a: %w[blank], b: %w[blank]},
    "validates_size_of :a, maximum: 3" => {a: %w[too_long]},
    "validates_numericality_of :a" => {a: %w[not_a_number]},
    "validates_associated :a" => {a: %w[invalid]},
    "validates :a, email: true" => {},
    "belongs_to :a" => {a: %w[required]},
    "belongs_to :a, optional: true" => {},
    "belongs_to :a, required: false" => {},
    "belongs_to :a, -> { active }, validate: true" => {a: %w[required invalid]},
    "delegated_type :a, types: %w[Message]" => {a: %w[required]},
    "has_one :a" => {},
    "has_one :a, required: true, dependent: :restrict_with_error" => {a: %w[required], base: %w[restrict_dependent_destroy.has_one]},
    "has_many :a, dependent: :restrict_with_error" => {a: %w[invalid], base: %w[restrict_dependent_destroy.has_many]},
    "has_many :a, validate: false" => {},
    "has_secure_password" => {password: %w[blank password_too_long too_long], password_challenge: %w[invalid], password_confirmation: %w[confirmation]},
    "has_secure_password :a, validations: false" => {},
    "enum :a, %i[x y], validate: true" => {a: %w[inclusion]},
    "enum :a, %i[x y]" => {},
    "def check = errors.add(:a, :taken)" => {a: %w[taken]},
    "def check = errors.add(:a)" => {a: %w[invalid]},
    "validates :a, uniqueness: {message: :blank}" => {a: %w[blank]},
    "other.belongs_to :a" => {}
  }.each do |code, used|
    context "with `#{code}`" do
      let(:model) { code }
      let(:texts) do
        types = I18n::Tasks::Scanners::PrismScanners::RailsErrorTypes::ALL.reject { |type| type.include?(".") }
        texts = %w[a b a_confirmation password password_challenge password_confirmation].to_h { |attribute| [attribute, types] }
        texts.merge("base" => %w[restrict_dependent_destroy.has_one restrict_dependent_destroy.has_many])
      end
      let(:locale_data) do
        super().tap do |data|
          base = data.dig("activerecord", "errors", "models", "user", "attributes", "base")
          base.replace("restrict_dependent_destroy" => {"has_one" => "text", "has_many" => "text"})
        end
      end

      it "keeps the texts of the errors it may add, and no other" do
        expected = used.flat_map { |attribute, types| types.map { |type| "#{attribute}.#{type}" } }
        all = texts.flat_map { |attribute, types| types.map { |type| "#{attribute}.#{type}" } }
        expect(all - unused).to match_array(expected)
        expect(missing).to be_empty
      end
    end
  end

  context "without any text in the app" do
    let(:model) { "validates :a, presence: true, length: {maximum: 3}\nbelongs_to :b\ndef check = errors.add(:base, :odd_one, message: \"Text\")" }
    let(:locale_data) { {} }

    it "reports nothing as missing, and has no used keys" do
      expect(missing).to be_empty
      expect(task.used_tree.leaves.to_a).to be_empty
    end
  end

  context "with texts at several levels" do
    let(:model) { "validates :a, :b, presence: true" }
    let(:texts) { {"a" => %w[blank]} }
    let(:model_texts) { {"blank" => "text"} }
    let(:locale_data) { super().merge("errors" => {"messages" => {"blank" => "text"}}) }

    it "keeps the first one that each attribute looks up" do
      expect(unused).to contain_exactly("errors.messages.blank")
    end
  end

  context "with a text as the message" do
    let(:model) { "validates :a, :b, presence: {message: \"is needed\"}, length: {maximum: 3, too_long: \"is long\"}" }
    let(:texts) { {"a" => %w[blank too_long]} }
    let(:model_texts) { {"blank" => "text"} }

    it "keeps only the texts for the attribute, which Rails prefers to the message" do
      expect(unused).to contain_exactly("blank")
    end
  end

  context "with a validation in a parent class" do
    let(:other_models) do
      <<~RUBY
        class Admin < User
          validates :b, presence: true
        end
        class Auditable < ApplicationRecord
          self.abstract_class = true
          validates :note, presence: true
        end
        class Invoice < Auditable
        end
      RUBY
    end
    let(:model) { "validates :a, presence: true" }
    let(:locale_data) do
      text = ->(attribute) { {"attributes" => {attribute => {"blank" => "text"}}} }
      {"activerecord" => {"errors" => {"models" => {"admin" => text["a"], "user" => text["b"], "auditable" => text["note"], "invoice" => text["note"]}}}}
    end

    it "keeps the texts of the classes that have records" do
      expect(unused).to contain_exactly("activerecord.errors.models.auditable.attributes.note.blank")
    end
  end

  context "with a plural text" do
    let(:model) { "validates :a, length: {maximum: 3}" }
    let(:locale_data) do
      {"activerecord" => {"errors" => {"models" => {"user" => {"attributes" => {"a" => {"too_long" => {"one" => "text", "other" => "text"}}}}}}}}
    end

    it "keeps all its forms" do
      expect(unused).to be_empty
    end
  end
end
