# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Prism scanner: error messages added in a parent or abstract model" do
  let(:task) { I18n::Tasks::BaseTask.new }
  let(:models) { {} }
  let(:messages) { {"unbilled" => "shared"} }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {
        base_locale: "en",
        locales: %w[en],
        search: {paths: %w[app/], prism: "rails"}
      }.to_yaml,
      "app/models/application_record.rb" => <<~RUBY,
        class ApplicationRecord < ActiveRecord::Base
          primary_abstract_class

          def check_all
            errors.add(:base, :from_application_record)
          end
        end
      RUBY
      "app/models/auditable.rb" => <<~RUBY,
        class Auditable < ApplicationRecord
          self.abstract_class = true
          validates :auditor, presence: {message: :unaudited}
        end
      RUBY
      "app/models/vehicle.rb" => <<~RUBY,
        class Vehicle < Auditable
          def check
            errors.add(:base, :broken)
          end
        end
      RUBY
      "app/models/billable.rb" => <<~RUBY,
        class Billable < ApplicationRecord
          self.abstract_class = true
          validate { errors.add(:base, :unbilled) }
        end
      RUBY
      "app/models/invoice.rb" => "class Invoice < Billable; end\n",
      "app/models/truck.rb" => "class Truck < Vehicle; end\n",
      "app/models/car.rb" => "class Car < Vehicle; end\n",
      "app/models/sports_car.rb" => "class SportsCar < Car; end\n",
      "app/models/house.rb" => "class House < ApplicationRecord; end\n",
      "config/locales/en.yml" => {"en" => {"activerecord" => {"errors" => {"messages" => messages, "models" => models}}}}.to_yaml
    }
  end

  context "when the messages are defined for subclasses" do
    let(:models) do
      {
        "sports_car" => {"attributes" => {"base" => {"broken" => "is broken"}}},
        "vehicle" => {"unaudited" => "not audited"},
        "house" => {"from_application_record" => "wrong", "broken" => "not a vehicle"}
      }
    end

    it "finds them, as Rails looks them up from the class of the record" do
      expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names).to be_empty
      expect(task.unused_locale_forest.to_siblings.key_names).to eq ["activerecord.errors.models.house.broken"]
    end
  end

  context "when several classes have a message of their own" do
    let(:models) do
      {
        "vehicle" => {"broken" => "parent", "attributes" => {"auditor" => {"unaudited" => "vehicle"}}},
        "car" => {"broken" => "car", "attributes" => {"base" => {"broken" => "car, read first"}}},
        "truck" => {"broken" => "truck", "unaudited" => "truck"},
        "house" => {"from_application_record" => "house"}
      }
    end

    it "counts the first text of each class as used" do
      # Every record of Car and SportsCar uses the text of the attribute
      expect(task.unused_locale_forest.to_siblings.key_names).to eq ["activerecord.errors.models.car.broken"]
      expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names).to be_empty
    end
  end

  context "when the only subclass of an abstract model has a text next to a shared one" do
    let(:models) { {"invoice" => {"unbilled" => "invoice, read first"}} }

    it "counts the text of the subclass as used" do
      expect(task.unused_locale_forest.to_siblings.key_names).to be_empty
    end
  end

  context "when the messages are not defined anywhere" do
    it "reports those of abstract classes under the key that all their subclasses read" do
      expect(task.missing_locale_forest(types: [:used]).to_siblings.key_names).to contain_exactly(
        "activerecord.errors.messages.from_application_record",
        "activerecord.errors.messages.unaudited",
        "activerecord.errors.models.vehicle.attributes.base.broken"
      )
    end
  end
end
