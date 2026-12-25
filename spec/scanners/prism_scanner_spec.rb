# frozen_string_literal: true

require "spec_helper"
require "tempfile"

RSpec.describe "PrismScanner" do
  describe "controllers" do
    it "detects controller" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action(:method_in_before_action1, only: :create)
          before_action('method_in_before_action2', except: %i[create])

          rescue_from(ActiveRecord::RecordNotFound) do |error|
            redirect_to(root_path, alert: t("controllers.record_not_found"))
          end

          def create
            value = t('.relative_key')
            @key = t('absolute_key')
            some_method || I18n.t('very_absolute_key') && other
            -> { I18n.t('.other_relative_key') }
            method_a
          end

          def custom_action
            value = if this
              t('.relative_key')
            else
              ::I18n.t('absolute_key2')
            end
            method_a
          end

          private

          def method_a
            t('.success')
          end

          def method_in_before_action1
            t('.before_action1')
          end

          def method_in_before_action2
            t('.before_action2')
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)
      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          absolute_key
          absolute_key2
          controllers.record_not_found
          events.create.before_action1
          events.create.relative_key
          events.create.success
          events.custom_action.before_action2
          events.custom_action.relative_key
          events.custom_action.success
          other_relative_key
          very_absolute_key
        ]
      )
    end

    it "controller - relative key" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def create
            t('.relative_key')
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)
      expect(occurrences.map(&:first).uniq).to match_array(
        %w[events.create.relative_key]
      )

      # Check candidate_keys
      expect(occurrences.map { |o| o.last.candidate_keys }.flatten.uniq).to match_array(
        %w[
          events.create.relative_key
          events.relative_key
        ]
      )
    end

    it "empty controller" do
      source = <<~RUBY
        class ApplicationController < ActionController::Base
        end
      RUBY
      expect(
        process_string("app/controllers/application_controller.rb", source)
      ).to be_empty
    end

    it "handles empty method" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def create
          end
        end
      RUBY

      expect(
        process_string("app/controllers/events_controller.rb", source)
      ).to be_empty
    end

    it "handles call with same name" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def new
            @user = User.new
          end
        end
      RUBY

      expect(
        process_string("app/controllers/events_controller.rb", source)
      ).to be_empty
    end

    it "handles more syntax" do
      occurrences =
        process_path("./spec/fixtures/prism_controller.rb")

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          prism.prism.index.label
          prism.prism.show.relative_key
          prism.show.assign
          prism.show.multiple
        ]
      )
    end

    it "handles before_action as lambda" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action -> { t('.before_action') }, only: :create
          before_action { non_existent if what? }
          before_action do
            t('.before_action2')
          end

          def create
            t('.relative_key')
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[events.create.relative_key events.create.before_action events.create.before_action2]
      )
    end

    it "matches before_action only and except against whole action names" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action :method_in_before_action1, only: :create
          before_action :method_in_before_action2, except: :create

          def create
          end

          def eat
          end

          private

          def method_in_before_action1
            t('.before_action1')
          end

          def method_in_before_action2
            t('.before_action2')
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[events.create.before_action1 events.eat.before_action2]
      )
    end

    it "applies a before_action with a non-literal only or except to every action" do
      source = <<~RUBY
        class EventsController < ApplicationController
          ACTIONS = %i[create].freeze

          before_action :method_in_before_action1, only: ACTIONS
          before_action :method_in_before_action2, except: ACTIONS

          def create
          end

          def show
          end

          private

          def method_in_before_action1
            t('.before_action1')
          end

          def method_in_before_action2
            t('.before_action2')
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          events.create.before_action1
          events.create.before_action2
          events.show.before_action1
          events.show.before_action2
        ]
      )
    end

    describe "before_action only and except" do
      def keys_for_options(options)
        source = <<~RUBY
          class EventsController < ApplicationController
            before_action :load_event, #{options}

            def a
            end

            def b
            end

            def c
            end

            private

            def load_event
              t('.before_action')
            end
          end
        RUBY

        process_string("app/controllers/events_controller.rb", source).map(&:first).uniq
      end

      it "applies to every action when only contains a method call" do
        expect(keys_for_options("only: [:a, some_call]")).to match_array(
          %w[events.a.before_action events.b.before_action events.c.before_action]
        )
      end

      it "applies to every action when except contains a method call" do
        expect(keys_for_options("except: [:a, some_call]")).to match_array(
          %w[events.a.before_action events.b.before_action events.c.before_action]
        )
      end

      it "applies to no action when only is empty" do
        expect(keys_for_options("only: []")).to be_empty
      end

      it "applies only, then removes except" do
        expect(keys_for_options("only: %i[a b], except: :b")).to match_array(%w[events.a.before_action])
      end
    end

    it "handles translation as argument" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def show
            link_to(path, title: t(".edit"))
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)
      expect(occurrences.map(&:first).uniq).to match_array(
        %w[events.show.edit]
      )
    end

    it "handles translation inside block" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def show
            component.title { t('.edit') }
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)
      expect(occurrences.map(&:first).uniq).to match_array(
        %w[events.show.edit]
      )
    end

    it "handles translation inside proc" do
      source = <<~RUBY
        class Parser
          DEFAULT_ERROR = proc do |invalid, valid|
            I18n.t("i18n_tasks.cmd.enum_opt.invalid", invalid: invalid, valid: valid * ", ")
          end
        end
      RUBY

      occurrences =
        process_string("lib/i18n/tasks/command/option_parsers/enum.rb", source)
      expect(occurrences.map(&:first).uniq).to match_array(
        %w[i18n_tasks.cmd.enum_opt.invalid]
      )
    end

    it "follows cyclic calls once from each action" do
      source = <<~RUBY
        class CyclicCallController
          def method_a
            t('.relative_key_a')
            method_b
          end

          def method_b
            t('.relative_key_b')
            method_a
          end
        end
      RUBY

      occurrences = process_string("spec/fixtures/cyclic_call_controller.rb", source)
      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          cyclic_call.method_a.relative_key_a
          cyclic_call.method_a.relative_key_b
          cyclic_call.method_b.relative_key_a
          cyclic_call.method_b.relative_key_b
        ]
      )
    end

    it "resolves keys in private methods that are called through other private methods" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action :authorize, only: :create
          before_action(only: :show) { deny }

          def create
            save
          end

          def show
          end

          private

          def save
            log
          end

          def log
            notify
          end

          def notify
            t(".success")
          end

          def authorize
            deny
          end

          def deny
            t(".denied")
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)
      expect(occurrences.map(&:first)).to match_array(
        %w[events.create.success events.create.denied events.show.denied]
      )
    end

    it "applies only and except to every method of a before_action with several" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action :load_event, :authorize, only: :show
          before_action :set_title, -> { t(".lambda") }, :log, except: :show

          def create
          end

          def show
          end

          private

          def load_event = t(".not_found")
          def authorize = t(".denied")
          def set_title = t(".title")
          def log = t(".log")
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)
      expect(occurrences.map(&:first)).to match_array(
        %w[events.show.not_found events.show.denied events.create.title events.create.lambda events.create.log]
      )
    end

    it "does not add the before_action keys of an action to the actions that call it" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action :load_event, only: :show

          def create
            show
          end

          def show
          end

          private

          def load_event
            t(".not_found")
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)
      expect(occurrences.map(&:first)).to eq(%w[events.show.not_found])
    end

    it "returns nothing if only relative keys and private methods" do
      source = <<~RUBY
        class EventsController
          private

          def method_b
            t('.relative_key')
          end
        end
      RUBY

      expect(
        process_string("app/controllers/events_controller.rb", source)
      ).to be_empty
    end

    it "detects calls in methods" do
      source = <<~RUBY
        class EventsController
          def create
            t('.relative_key')
            I18n.t("absolute_key")
            method_b
          end

          def method_b
            t('.error')
            t("absolute_error")
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          absolute_key
          absolute_error
          events.create.relative_key
          events.create.error
          events.method_b.error
        ]
      )
    end

    it "handles controller nested in modules" do
      source = <<~RUBY
        module Admin
          class EventsController
            def create
              t('.relative_key')
              I18n.t("absolute_key")
              I18n.t(".relative_key_with_receiver")
            end
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/admin/events_controller.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          absolute_key
          admin.events.create.relative_key
          relative_key_with_receiver
        ]
      )
    end

    it "looks controller keys up in the action, then the controller, as Rails does" do
      source = <<~RUBY
        module Admin
          class EventsController < ApplicationController
            def create = t(".created")
          end
        end
      RUBY
      occurrences = process_string("app/controllers/admin/events_controller.rb", source)
      # Not admin.created: Rails never looks above the controller.
      expect(occurrences.map { |_key, occurrence| occurrence.candidate_keys })
        .to eq([%w[admin.events.create.created admin.events.created]])
    end

    it "uses the whole name of compact modules for relative keys" do
      source = <<~RUBY
        module Decidim::Admin
          class EventsController < ApplicationController
            def create = t(".created")
          end
        end
      RUBY
      occurrences = process_string("app/controllers/decidim/admin/events_controller.rb", source)
      expect(occurrences.map { |_key, occurrence| occurrence.candidate_keys })
        .to eq([%w[decidim.admin.events.create.created decidim.admin.events.created]])
    end

    it "uses the whole name of a compact module in model keys, as Rails's model_name does" do
      source = <<~RUBY
        module Shop::Admin
          class Book < ApplicationRecord
            def label = self.class.human_attribute_name(:title)
          end
        end
      RUBY
      expect(process_string("app/models/shop/admin/book.rb", source).map(&:first))
        .to eq(%w[activerecord.attributes.shop/admin/book.title])
    end

    it "ignores a leading :: in model keys" do
      source = <<~RUBY
        module ::Shop
          class Item < ApplicationRecord
          end

          class Ware < Item
            def label = self.class.human_attribute_name(:title)
          end
        end
      RUBY
      expect(process_string("app/models/shop/ware.rb", source).map { |_, occurrence| occurrence.candidate_keys })
        .to eq([%w[activerecord.attributes.shop/ware.title activerecord.attributes.shop/item.title attributes.title]])
    end

    it "resolves relative keys in and around a class with a dynamic name" do
      source = <<~RUBY
        class EventsController < ApplicationController
          class self::Error < StandardError
            def message = t(".failed")
          end

          def create = t(".created")
        end
      RUBY
      expect(process_string("app/controllers/events_controller.rb", source).map(&:first))
        .to eq(%w[events.create.created])
    end

    it "uses the whole name of classes nested in a compact class" do
      source = <<~RUBY
        class Blog::TableComponent < ViewComponent::Base
          def call = t(".caption")

          class RowComponent < ViewComponent::Base
            def call = t(".cell")
          end
        end
      RUBY
      expect(process_string("app/components/blog/table_component.rb", source).map(&:first))
        .to eq(%w[blog.table_component.caption blog.table_component.row_component.cell])
    end

    it "resolves keys in private methods of components, as ViewComponent does" do
      source = <<~RUBY
        class Blog::CardComponent < ViewComponent::Base
          private

          def label = t(".label")
        end
      RUBY
      expect(process_string("app/components/blog/card_component.rb", source).map(&:first))
        .to eq(%w[blog.card_component.label])
    end

    it "handles controller with namespaced class name" do
      source = <<~RUBY
        class Admins::TestScopes::EventsController
          def create
            t('.relative_key')
            I18n.t("absolute_key")
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/admin/events_controller.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[absolute_key admins.test_scopes.events.create.relative_key]
      )
    end

    it "rails - model_name.human" do # rubocop:disable RSpec/MultipleExpectations
      source = <<~RUBY
        Event.model_name.human(count: 2)
        Event.model_name.human
        Participant.model_name.human(count: :other)
        Participant.model_name.human(count: :random_key_becomes_plural)
        object.class.model_name.human(count: 2)
      RUBY

      occurrences = process_string("app/lib/script.rb", source)

      expect(occurrences.map(&:first)).to match_array(
        %w[
          activerecord.models.event.one
          activerecord.models.event.other
          activerecord.models.participant.other
          activerecord.models.participant.other
        ]
      )

      occurrence = occurrences[0].last
      expect(occurrence.raw_key).to eq("activerecord.models.event.other")
      expect(occurrence.path).to eq("app/lib/script.rb")
      expect(occurrence.line_num).to eq(1)
      expect(occurrence.line).to eq("Event.model_name.human(count: 2)")
      expect(occurrence.candidate_keys).to eq(
        ["activerecord.models.event.other", "activerecord.models.event"]
      )

      occurrence = occurrences[1].last
      expect(occurrence.raw_key).to eq("activerecord.models.event.one")
      expect(occurrence.path).to eq("app/lib/script.rb")
      expect(occurrence.line_num).to eq(2)
      expect(occurrence.line).to eq("Event.model_name.human")
      expect(occurrence.plural).to be(true)

      occurrence = occurrences[2].last
      expect(occurrence.raw_key).to eq("activerecord.models.participant.other")
      expect(occurrence.path).to eq("app/lib/script.rb")
      expect(occurrence.line_num).to eq(3)
      expect(occurrence.line).to eq("Participant.model_name.human(count: :other)")

      occurrence = occurrences[3].last
      expect(occurrence.raw_key).to eq("activerecord.models.participant.other")
      expect(occurrence.path).to eq("app/lib/script.rb")
      expect(occurrence.line_num).to eq(4)
      expect(occurrence.line).to eq("Participant.model_name.human(count: :random_key_becomes_plural)")
    end

    it "rails - human_attribute_name" do
      source = <<~RUBY
        Event.human_attribute_name(:title)
        Event.human_attribute_name('title')
        Participant.human_attribute_name(:status)
        object.class.human_attribute_name(:title)
        object.class.human_attribute_name(title_sym)
        @cable.class.human_attribute_name(:category)
        klass.human_attribute_name(:name)
        human_attribute_name(:no_class)
      RUBY

      occurrences = process_string("app/lib/script.rb", source)

      expect(occurrences.map(&:first)).to match_array(
        %w[
          activerecord.attributes.event.title
          activerecord.attributes.event.title
          activerecord.attributes.participant.status
        ]
      )

      occurrence = occurrences[0].last
      expect(occurrence.raw_key).to eq("activerecord.attributes.event.title")
      expect(occurrence.candidate_keys).to eq(
        ["activerecord.attributes.event.title", "attributes.title"]
      )
      expect(occurrence.plural).to be(true)
    end

    it "marks Rails model and attribute names as plural, since Rails passes count" do
      source = <<~RUBY
        Event.model_name.human(option_name => value)
        Event.human_attribute_name(:title, count: 2)
        # Other options, e.g. `default:`, may stop Rails from using the key
        Event.human_attribute_name(:name, option_name => value)
      RUBY

      occurrences = process_string("app/lib/script.rb", source)

      expect(occurrences.map(&:first)).to match_array(
        %w[activerecord.models.event.one activerecord.attributes.event.title]
      )
      expect(occurrences.map { |_key, occurrence| occurrence.plural }).to all(be(true))
    end

    it "rails - model methods - inside the class" do
      source = <<~RUBY
        class Event < ApplicationRecord
          def to_s
            model_name.human(count: 1)
            model_name.human(count: :other)
            self.class.model_name.human(count: 2)
          end

          def category
            human_attribute_name(:category) || self.class.human_attribute_name(:category)
          end

          def other_method
            translation = Participant.human_attribute_name(:status)
            Participant.model_name.human(count: 1)
          end

          def key
            :category
          end

          def value
            human_attribute_name(key)
          end
        end
      RUBY

      occurrences = process_string("app/models/event.rb", source)

      expect(occurrences.map(&:first)).to match_array(
        %w[
          activerecord.models.event.one
          activerecord.models.event.other
          activerecord.models.event.other
          activerecord.attributes.event.category
          activerecord.attributes.event.category
          activerecord.attributes.participant.status
          activerecord.models.participant.one
        ]
      )

      occurrence = occurrences[0].last
      expect(occurrence.raw_key).to eq("activerecord.models.event.one")
      expect(occurrence.path).to eq("app/models/event.rb")
      expect(occurrence.line_num).to eq(3)
      expect(occurrence.line).to eq("    model_name.human(count: 1)")

      occurrence = occurrences[1].last
      expect(occurrence.raw_key).to eq("activerecord.models.event.other")
      expect(occurrence.path).to eq("app/models/event.rb")
      expect(occurrence.line_num).to eq(4)
      expect(occurrence.line).to eq("    model_name.human(count: :other)")

      occurrence = occurrences[4].last
      expect(occurrence.raw_key).to eq("activerecord.attributes.event.category")
      expect(occurrence.path).to eq("app/models/event.rb")
      expect(occurrence.line_num).to eq(9)
      expect(occurrence.line).to eq("    human_attribute_name(:category) || self.class.human_attribute_name(:category)")
    end

    it "includes parent model keys as candidates for STI models" do
      source = <<~RUBY
        class BaseRecord < ApplicationRecord
          self.abstract_class = true
        end

        class Location < BaseRecord
        end

        class Datacenter < Location
          def labels
            [
              human_attribute_name(:identifier),
              human_attribute_name("status.active"),
              model_name.human(count: 1)
            ]
          end
        end
      RUBY

      occurrences = process_string("app/models/datacenter.rb", source)
      candidates_by_key = occurrences.to_h { |key, occ| [key, occ.candidate_keys] }

      expect(candidates_by_key["activerecord.attributes.datacenter.identifier"]).to eq(
        %w[
          activerecord.attributes.datacenter.identifier
          activerecord.attributes.location.identifier
          attributes.identifier
        ]
      )
      expect(candidates_by_key["activerecord.attributes.datacenter/status.active"]).to eq(
        %w[
          activerecord.attributes.datacenter/status.active
          activerecord.attributes.location/status.active
          activerecord.attributes.status.active
          attributes.status.active
          attributes.active
        ]
      )
      expect(candidates_by_key["activerecord.models.datacenter.one"]).to eq(
        %w[
          activerecord.models.datacenter.one
          activerecord.models.datacenter
          activerecord.models.location.one
          activerecord.models.location
        ]
      )
    end

    it "uses the activemodel scope for Active Model classes and their subclasses" do
      source = <<~RUBY
        class SignupForm
          include ActiveModel::Model

          def labels
            [human_attribute_name(:email), model_name.human]
          end
        end

        class InviteForm < SignupForm
          def label
            human_attribute_name("address.city")
          end
        end

        class Search
          include ::ActiveModel::API
        end

        class Filter
          include ActiveModel::Validations
        end

        class Label
          extend ActiveModel::Translation
        end

        class Report < ApplicationRecord
        end
      RUBY
      calls = <<~RUBY
        Search.human_attribute_name(:query)
        Filter.model_name.human(count: 2)
        Label.human_attribute_name(:text)
        Report.human_attribute_name(:title)
        Unknown.human_attribute_name(:name)
      RUBY

      occurrences = process_string("app/models/forms.rb", source + calls)
      candidates_by_key = occurrences.to_h { |key, occ| [key, occ.candidate_keys] }

      expect(candidates_by_key.keys).to contain_exactly(
        "activemodel.attributes.signup_form.email",
        "activemodel.models.signup_form.one",
        "activemodel.attributes.invite_form/address.city",
        "activemodel.attributes.search.query",
        "activemodel.models.filter.other",
        "activemodel.attributes.label.text",
        "activerecord.attributes.report.title",
        "activerecord.attributes.unknown.name"
      )
      expect(candidates_by_key["activemodel.attributes.invite_form/address.city"]).to eq(
        %w[
          activemodel.attributes.invite_form/address.city
          activemodel.attributes.signup_form/address.city
          activemodel.attributes.address.city
          attributes.address.city
          attributes.city
        ]
      )
      expect(candidates_by_key["activemodel.models.signup_form.one"]).to eq(
        %w[activemodel.models.signup_form.one activemodel.models.signup_form]
      )
    end

    it "looks up only the superclasses that are Active Model classes" do
      source = <<~RUBY
        class Base
        end

        class Form < Base
          include ActiveModel::Model
        end

        class ContactForm < Form
          def label
            human_attribute_name(:name)
          end
        end
      RUBY

      occurrences = process_string("app/models/contact_form.rb", source)
      expect(occurrences.first.last.candidate_keys).to eq(
        %w[
          activemodel.attributes.contact_form.name
          activemodel.attributes.form.name
          attributes.name
        ]
      )
    end

    it "keeps the activerecord scope for Active Record models that include Active Model modules" do
      source = <<~RUBY
        class Location < ApplicationRecord
          include ActiveModel::Validations
        end

        class Datacenter < Location
          include ActiveModel::Model

          def label
            human_attribute_name(:identifier)
          end
        end
      RUBY

      occurrences = process_string("app/models/datacenter.rb", source)
      expect(occurrences.first.last.candidate_keys).to eq(
        %w[
          activerecord.attributes.datacenter.identifier
          activerecord.attributes.location.identifier
          attributes.identifier
        ]
      )
    end

    it "handles cyclic class inheritance without looping" do
      source = <<~RUBY
        class Alpha < Beta
          def label
            human_attribute_name(:name)
          end
        end

        class Beta < Alpha
        end
      RUBY

      occurrences = process_string("app/models/cycle.rb", source)
      expect(occurrences.first.last.candidate_keys).to eq(
        %w[
          activerecord.attributes.alpha.name
          activerecord.attributes.beta.name
          attributes.name
        ]
      )
    end

    it "follows concrete namespaced parents that shadow framework base class names" do
      source = <<~RUBY
        module Billing
          class ApplicationRecord < ::ApplicationRecord
          end

          class Invoice < ApplicationRecord
            def label
              human_attribute_name(:total)
            end
          end
        end
      RUBY

      occurrences = process_string("app/models/billing/invoice.rb", source)
      expect(occurrences.first.last.candidate_keys).to eq(
        %w[
          activerecord.attributes.billing/invoice.total
          activerecord.attributes.billing/application_record.total
          attributes.total
        ]
      )
    end

    it "stops inheritance lookup at self.primary_abstract_class and self.abstract_class!" do
      source = <<~RUBY
        class PrimaryBase < ApplicationRecord
          self.primary_abstract_class
        end

        class Location < PrimaryBase
          def label
            human_attribute_name(:identifier)
          end
        end

        class SecondaryBase < ApplicationRecord
          self.abstract_class!
        end

        class Rack < SecondaryBase
          def label
            human_attribute_name(:code)
          end
        end
      RUBY

      occurrences = process_string("app/models/abstract_bases.rb", source)
      candidates_by_key = occurrences.to_h { |key, occ| [key, occ.candidate_keys] }

      expect(candidates_by_key["activerecord.attributes.location.identifier"]).to eq(
        %w[
          activerecord.attributes.location.identifier
          attributes.identifier
        ]
      )
      expect(candidates_by_key["activerecord.attributes.rack.code"]).to eq(
        %w[
          activerecord.attributes.rack.code
          attributes.code
        ]
      )
    end

    it "resolves superclasses using Ruby lexical nesting for compact module syntax" do
      source = <<~RUBY
        class Location < ApplicationRecord
        end

        module Infra
          class Location < ::ApplicationRecord
          end
        end

        module Infra::Storage
          class CompactDatacenter < Location
          end
        end

        module Infra
          module Storage
            class NestedDatacenter < Location
            end
          end
        end

        Infra::Storage::CompactDatacenter.human_attribute_name(:identifier)
        Infra::Storage::NestedDatacenter.human_attribute_name(:identifier)
      RUBY

      occurrences = process_string("app/models/infra/storage/datacenters.rb", source)
      candidates_by_key = occurrences.to_h { |key, occ| [key, occ.candidate_keys] }

      expect(candidates_by_key["activerecord.attributes.infra/storage/compact_datacenter.identifier"]).to eq(
        %w[
          activerecord.attributes.infra/storage/compact_datacenter.identifier
          activerecord.attributes.location.identifier
          attributes.identifier
        ]
      )
      expect(candidates_by_key["activerecord.attributes.infra/storage/nested_datacenter.identifier"]).to eq(
        %w[
          activerecord.attributes.infra/storage/nested_datacenter.identifier
          activerecord.attributes.infra/location.identifier
          attributes.identifier
        ]
      )
    end

    it "formats multi-dot human_attribute_name keys and Rails generic fallbacks" do
      source = <<~RUBY
        class Location < ApplicationRecord
        end

        class Datacenter < Location
          def label
            human_attribute_name("details.status.active")
          end
        end
      RUBY

      occurrences = process_string("app/models/datacenter.rb", source)
      expect(occurrences.first.last.candidate_keys).to eq(
        %w[
          activerecord.attributes.datacenter/details/status.active
          activerecord.attributes.location/details/status.active
          activerecord.attributes.details/status.active
          attributes.details/status.active
          attributes.active
        ]
      )
    end

    it "resolves unqualified model receivers within lexical namespaces while keeping :: anchored" do
      source = <<~RUBY
        class TopLocation < ApplicationRecord
        end

        class Datacenter < TopLocation
        end

        module Infra
          class Location < ::ApplicationRecord
          end

          class Datacenter < Location
          end

          class Presenter
            def labels
              [
                Datacenter.human_attribute_name(:identifier),
                Datacenter.model_name.human(count: 1),
                ::Datacenter.human_attribute_name(:identifier),
                ::Datacenter.model_name.human(count: 1)
              ]
            end
          end
        end
      RUBY

      occurrences = process_string("app/models/infra/presenter.rb", source)
      candidates_by_key = occurrences.to_h { |key, occ| [key, occ.candidate_keys] }

      expect(candidates_by_key["activerecord.attributes.infra/datacenter.identifier"]).to eq(
        %w[
          activerecord.attributes.infra/datacenter.identifier
          activerecord.attributes.infra/location.identifier
          attributes.identifier
        ]
      )
      expect(candidates_by_key["activerecord.models.infra/datacenter.one"]).to eq(
        %w[
          activerecord.models.infra/datacenter.one
          activerecord.models.infra/datacenter
          activerecord.models.infra/location.one
          activerecord.models.infra/location
        ]
      )
      expect(candidates_by_key["activerecord.attributes.datacenter.identifier"]).to eq(
        %w[
          activerecord.attributes.datacenter.identifier
          activerecord.attributes.top_location.identifier
          attributes.identifier
        ]
      )
      expect(candidates_by_key["activerecord.models.datacenter.one"]).to eq(
        %w[
          activerecord.models.datacenter.one
          activerecord.models.datacenter
          activerecord.models.top_location.one
          activerecord.models.top_location
        ]
      )
    end
  end

  describe "controller method visibility and callbacks" do
    it "keeps candidate keys of calls added by a before_action" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action :load_labels

          def create
          end

          private

          def load_labels
            Event.human_attribute_name(:title)
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map { |_key, occurrence| occurrence.candidate_keys }.uniq).to eq(
        [%w[activerecord.attributes.event.title attributes.title]]
      )
    end

    it "skips a before_action whose callback is an object or a class" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action AuthenticationFilter.new, only: :create
          before_action AuthorizationFilter

          def create
            t('.relative_key')
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first)).to match_array(%w[events.create.relative_key])
    end

    it "makes only the named methods private with private :name or private def" do
      source = <<~RUBY
        class EventsController < ApplicationController
          private :helper_a
          protected :helper_b

          def create
            t('.create')
          end

          def helper_a
            t('.helper_a')
          end

          def helper_b
            t('.helper_b')
          end

          private def helper_c
            t('.helper_c')
          end

          def show
            t('.show')
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first)).to match_array(%w[events.create.create events.show.show])
    end

    it "makes the methods after public or protected public or not actions" do
      source = <<~RUBY
        class EventsController < ApplicationController
          protected

          def helper
            t('.helper')
          end

          public

          def create
            t('.create')
          end

          private

          def other_helper
            t('.other_helper')
          end

          public :other_helper
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first)).to match_array(
        %w[events.create.create events.other_helper.other_helper]
      )
    end

    it "ignores visibility calls outside the class body" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def create
            private
            t('.create')
          end

          def show
            t('.show')
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first)).to match_array(%w[events.create.create events.show.show])
    end
  end

  describe "mailers" do
    it "detects mailer" do
      source = <<~RUBY
        class UserMailer < ApplicationMailer
          def welcome_email(user)
            @user = user
            # Make sure it does not expect `.subject` from this method
            mail(to: @user.email, subject: t('.subject_with_other_key'))
          end

          def notification_email(user)
            @user = user
            mail(to: @user.email, subject: default_i18n_subject)
          end

          def other_email(user)
            mail(to: user.email)
          end
        end
      RUBY

      occurrences =
        process_string("app/mailers/user_mailer.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          user_mailer.notification_email.subject
          user_mailer.other_email.subject
          user_mailer.welcome_email.subject_with_other_key
        ]
      )
    end
  end

  describe "magic comments" do
    it "i18n-tasks-use" do
      source = <<~'RUBY'
        # i18n-tasks-use t('translation.from.comment')
        SpecialMethod.translate_it
        # i18n-tasks-use t('scoped.translation.key1')
        I18n.t("scoped.translation.#{variable}")

        # i18n-tasks-use t('translation.from.comment2')
        # i18n-tasks-use t('translation.from.comment3')
      RUBY

      occurrences =
        process_string("spec/fixtures/used_keys/app/controllers/a.rb", source)

      expect(occurrences.size).to eq(4)

      expect(occurrences.map(&:first)).to match_array(
        %w[
          translation.from.comment
          scoped.translation.key1
          translation.from.comment2
          translation.from.comment3
        ]
      )

      occurrence = occurrences.find { |key, _| key == "translation.from.comment" }.last
      expect(occurrence.path).to eq(
        "spec/fixtures/used_keys/app/controllers/a.rb"
      )
      expect(occurrence.line_num).to eq(2)
      expect(occurrence.line).to eq("SpecialMethod.translate_it")

      occurrence = occurrences.find { |key, _| key == "scoped.translation.key1" }.last
      expect(occurrence.path).to eq(
        "spec/fixtures/used_keys/app/controllers/a.rb"
      )
      expect(occurrence.line_num).to eq(4)
      expect(occurrence.line).to eq(
        "I18n.t(\"scoped.translation.\#{variable}\")"
      )

      occurrence = occurrences.find { |key, _| key == "translation.from.comment3" }.last
      expect(occurrence.path).to eq(
        "spec/fixtures/used_keys/app/controllers/a.rb"
      )
      expect(occurrence.line_num).to eq(4)
      expect(occurrence.line).to eq(
        "I18n.t(\"scoped.translation.\#{variable}\")"
      )
    end

    it "i18n-tasks-use - inside arguments" do
      source = <<~RUBY
        validate :ticket_number,
          # i18n-tasks-use t('activerecord.errors.messages.numeric_with_optional_hash')
          numericality: { only_integer: true, message: :numeric_with_optional_hash }
      RUBY

      occurrences =
        process_string("spec/fixtures/used_keys/app/controllers/a.rb", source)

      expect(occurrences.size).to eq(1)

      expect(occurrences.map(&:first)).to match_array(
        %w[
          activerecord.errors.messages.numeric_with_optional_hash
        ]
      )
    end

    it "i18n-tasks-use - inside method with relative key" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def create
            # i18n-tasks-use t('.from_comment')
            helper_call
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first)).to match_array(
        %w[
          events.create.from_comment
        ]
      )
    end

    it "i18n-tasks-use - Rails calls with candidate keys" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def create
            # i18n-tasks-use Event.human_attribute_name(:title)
            helper_call
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map { |key, occurrence| [key, occurrence.candidate_keys] }).to eq(
        [["activerecord.attributes.event.title", %w[activerecord.attributes.event.title attributes.title]]]
      )
    end

    it "i18n-tasks-use - inside array arguments" do
      source = <<~RUBY
        validate(
          :ticket_number,
          # i18n-tasks-use t('comment.from.array.arguments')
          :numericality
        )
      RUBY

      occurrences =
        process_string("spec/fixtures/used_keys/app/controllers/a.rb", source)

      expect(occurrences.map(&:first)).to include("comment.from.array.arguments")
    end

    it "i18n-tasks-use - end of method definition" do
      source = <<~RUBY
        class SomeClass
          def method
            a + b
            # i18n-tasks-use t('magic.from_end_of_method')
          end
        end
      RUBY

      occurrences =
        process_string("ruby.rb", source)

      expect(occurrences.map(&:first)).to include("magic.from_end_of_method")
    end

    it "i18n-tasks-use - before local variable assignment" do
      source = <<~RUBY
        class EventsController < ApplicationController
          def create
            if condition
              # i18n-tasks-use t('.from_assignment')
              value = something
            end
          end
        end
      RUBY

      occurrences =
        process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first)).to include("events.create.from_assignment")
    end

    it "i18n-tasks-use - malformed payload does not raise" do
      source = <<~RUBY
        # i18n-tasks-use t('broken.key'
        helper_call
      RUBY

      expect {
        process_string("spec/fixtures/used_keys/app/controllers/a.rb", source)
      }.not_to raise_error
    end

    it "i18n-tasks-skip-prism" do
      scanner =
        I18n::Tasks::Scanners::RubyScanner.new(
          config: {
            prism: "rails",
            relative_roots: ["spec/fixtures/used_keys/app/controllers"]
          }
        )

      occurrences =
        scanner.send(
          :scan_file,
          "spec/fixtures/used_keys/app/controllers/events_controller.rb"
        )
      # The `events.method_a.from_before_action` would not be detected by prism
      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          absolute_key
          events.create.relative_key
          events.method_a.from_before_action
          very_absolute_key
        ]
      )
    end

    it "attaches comments to nodes only when the file has a magic comment" do
      plain = "# A plain comment\nt('plain.key')\n"
      magic = "# i18n-tasks-use t('magic.key')\nt('plain.key')\n"

      expect(attached_comments(plain)).to be_empty
      expect(attached_comments(magic)).not_to be_empty
    end
  end

  describe "syntax" do
    it "calling model_name with safe navigation" do
      # https://github.com/glebm/i18n-tasks/issues/732
      source = <<~RUBY
        class Blueprint < Blueprinter
          field(:type) do |history, _opts|
            (history.residence || history.residence_type.safe_constantize)&.model_name&.human
            t('a')
          end
        end
      RUBY

      occurrences = process_string("app/blueprints/blueprint.rb", source)

      expect(occurrences.map(&:first)).to match_array(%w[a])

      occurrence = occurrences.first.last
      expect(occurrence.path).to eq("app/blueprints/blueprint.rb")
      expect(occurrence.line_num).to eq(4)
      expect(occurrence.line).to eq("    t('a')")
    end

    it "returns the whole source line, as line_pos is a column in it" do
      source = <<~RUBY
        class Event < ApplicationRecord
          def to_s
            ["€", created_at, model_name.human].join(" ")
          end
        end
      RUBY

      occurrence = process_string("app/models/event.rb", source).first.last
      expect(occurrence.line).to eq('    ["€", created_at, model_name.human].join(" ")')
      expect(occurrence.line[occurrence.line_pos..]).to start_with("model_name.human")
    end
  end

  it "class" do
    source = <<~RUBY
      class Event
        def what
          t('a')
          t('.relative')
          I18n.t('b')
        end
      end
    RUBY
    occurrences = process_string("app/models/event.rb", source)

    expect(occurrences.map(&:first)).to match_array(%w[a b])

    occurrence = occurrences.first.last
    expect(occurrence.path).to eq("app/models/event.rb")
    expect(occurrence.line_num).to eq(3)
    expect(occurrence.line).to eq("    t('a')")

    occurrence = occurrences.last.last

    expect(occurrence.path).to eq("app/models/event.rb")
    expect(occurrence.line_num).to eq(5)
    expect(occurrence.line).to eq("    I18n.t('b')")
  end

  it "file without class" do
    source = <<~RUBY
      t("what.is.this", parameter: I18n.translate("other.thing"))
    RUBY

    occurrences =
      process_string("spec/fixtures/file_without_class.rb", source)

    expect(occurrences.map(&:first).uniq).to match_array(
      %w[what.is.this other.thing]
    )
  end

  it "visits the arguments of translate calls on other receivers" do
    source = <<~RUBY
      Service.translate(t("inner.key"), scope: I18n.t("scope.key"))
    RUBY

    occurrences = process_string("spec/fixtures/file_without_class.rb", source)

    expect(occurrences.map(&:first)).to match_array(%w[inner.key scope.key])
  end

  describe "default: values" do
    it "keeps a literal default: string or hash of strings for add-missing" do
      source = <<~RUBY
        t("users.abs", default: "Hello there")
        I18n.t("joined", :default => "Two " "parts")
        t("plural", default: {one: "One", "other" => "Many", few: few_text})
        t("plain")
      RUBY

      occurrences = process_string("spec/fixtures/file_without_class.rb", source)

      expect(occurrences.to_h { |key, occurrence| [key, occurrence.default_arg] }).to eq(
        "users.abs" => "Hello there",
        "joined" => "Two parts",
        "plural" => {"one" => "One", "other" => "Many", "few" => nil},
        "plain" => nil
      )
    end

    it "reads the value of the string, with escapes and heredoc indentation" do
      source = <<~'RUBY'
        t("quote", default: "Say \"hi\"")
        t("lines", default: 'It\'s' "\nhere")
        t("heredoc", default: <<~TEXT)
          Line one
            indented
        TEXT
      RUBY

      occurrences = process_string("spec/fixtures/file_without_class.rb", source)

      expect(occurrences.to_h { |key, occurrence| [key, occurrence.default_arg] }).to eq(
        "quote" => 'Say "hi"',
        "lines" => "It's\nhere",
        "heredoc" => "Line one\n  indented\n"
      )
    end

    it "does not give a magic comment or another Rails call the default: of the call it is next to" do
      source = <<~'RUBY'
        class UserMailer < ApplicationMailer
          def welcome
            # i18n-tasks-use t('statuses.active')
            t("statuses.#{status}", default: "Unknown")
            mail(to: user.email, default: "Not a subject")
          end
        end
      RUBY

      occurrences = process_string("app/mailers/user_mailer.rb", source)

      expect(occurrences.to_h { |key, occurrence| [key, occurrence.default_arg] }).to eq(
        "statuses.active" => nil,
        "user_mailer.welcome.subject" => nil
      )
    end

    # Rails looks a Symbol or an Array default up as keys, so it is not text to write.
    it "does not read a Symbol, an Array or a dynamic default: as text" do
      source = <<~RUBY
        t("sym", default: :other_key)
        t("array", default: [:other_key, "Text"])
        t("dynamic", default: "Hello \#{name}")
      RUBY

      occurrences = process_string("spec/fixtures/file_without_class.rb", source)

      expect(occurrences.map { |_key, occurrence| occurrence.default_arg }).to eq([nil, nil, nil])
    end

    it "keeps the default: of a call reached through a before_action" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action :set_title

          def show
          end

          private

          def set_title
            @title = t(".title", default: "Event")
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.to_h { |key, occurrence| [key, occurrence.default_arg] }).to eq(
        "events.show.title" => "Event"
      )
    end
  end

  describe "arguments that cannot be read statically" do
    it "does not read a later argument as the key" do
      source = <<~RUBY
        t(key_for(record), "not.a.key")
        I18n.t(params[:key], :also_not_a_key)
        t(dynamic, scope: "events")
        t("static.key", default: compute_default)
      RUBY

      occurrences = process_string("spec/fixtures/file_without_class.rb", source)

      expect(occurrences.map(&:first)).to eq(%w[static.key])
    end

    it "uses the plural model name for a count that cannot be read statically" do
      source = <<~RUBY
        Event.model_name.human(count: events.size)
        Participant.model_name.human(count: count)
      RUBY

      occurrences = process_string("app/lib/script.rb", source)

      expect(occurrences.map(&:first)).to eq(
        %w[activerecord.models.event.other activerecord.models.participant.other]
      )
    end

    it "does not limit a before_action to actions it cannot read" do
      source = <<~RUBY
        class EventsController < ApplicationController
          before_action :load_title, only: ACTIONS

          def create
          end

          private

          def load_title
            t(".title")
          end
        end
      RUBY

      occurrences = process_string("app/controllers/events_controller.rb", source)

      expect(occurrences.map(&:first)).to eq(%w[events.create.title])
    end
  end

  describe "translation options" do
    it "handles scope" do
      source = <<~RUBY
        scope = 'special.events'
        # These should be detected
        t('scope_string', scope: 'events.descriptions')
        I18n.t('scope_array', scope: ['events', 'titles'])
        I18n.t("scope_array_symbol", scope: %i[events descriptions])
        I18n.t("scope_array_words", scope: %w[events descriptions])

        # Cannot handle, should ignore
        I18n.t("scope_with_known_variable", scope: ["this", "that", scope])
        I18n.t("scope_with_unknown", scope: ["this", "that", unknown, "other"])
        I18n.t(model.key, **translation_options(model))
        I18n.t("success", scope: scope)
      RUBY

      occurrences = process_string("scope.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          events.descriptions.scope_string
          events.titles.scope_array
          events.descriptions.scope_array_symbol
          events.descriptions.scope_array_words
        ]
      )
    end
  end

  describe "dynamic keys" do
    let(:source) do
      <<~'RUBY'
        class UserMailer < ApplicationMailer
          def welcome
            t("admin.roles.privileges.#{privilege}_description")
            I18n.t(:"statuses.#{status}.title")
            I18n.t(:subject, scope: ['devise.mailer', action_name])
            t(:title, scope: [:kinds, kind, "list"])
            t("static.key")
            t("adjacent." "#{part}")
            Product.human_attribute_name("status.#{status}")
            Product.human_attribute_name("status.active")
            t(:dynamic_scope_variable, scope: kind)
          end
        end
      RUBY
    end

    it "are skipped in strict mode" do
      occurrences = process_string("app/mailers/user_mailer.rb", source)

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          static.key
          activerecord.attributes.product/status.active
        ]
      )
    end

    it "keep the source of their dynamic parts with strict: false" do
      occurrences = process_string("app/mailers/user_mailer.rb", source, strict: false)

      expect(occurrences.map(&:first).uniq).to contain_exactly(
        "admin.roles.privileges.\#{privilege}_description",
        "statuses.\#{status}.title",
        "devise.mailer.\#{action_name}.subject",
        "kinds.\#{kind}.list.title",
        "static.key",
        "adjacent.\#{part}",
        "activerecord.attributes.product/status.active"
      )
    end

    it "resolves relative dynamic keys with strict: false" do
      view_occurrences = process_string(
        "app/views/events/show.html.erb",
        "t('.\#{kind}')",
        strict: false
      )
      expect(view_occurrences.map(&:first)).to eq(["events.show.\#{kind}"])

      controller_source = <<~'RUBY'
        class EventsController < ApplicationController
          def create
            t(".#{kind}")
          end
        end
      RUBY
      controller_occurrences = process_string(
        "app/controllers/events_controller.rb",
        controller_source,
        strict: false
      )
      expect(controller_occurrences.map(&:first)).to eq(["events.create.\#{kind}"])
      expect(controller_occurrences.first.last.candidate_keys).to eq(
        ["events.create.\#{kind}", "events.\#{kind}"]
      )
    end

    it "keeps dots inside the source of dynamic parts with strict: false" do
      controller_source = <<~'RUBY'
        class EventsController < ApplicationController
          def create
            I18n.t("answers.#{rand(1..20)}")
            t(".#{rand(1...3)}")
          end
        end
      RUBY
      occurrences = process_string(
        "app/controllers/events_controller.rb",
        controller_source,
        strict: false
      )
      expect(occurrences.map(&:first)).to eq(["answers.\#{rand(1..20)}", "events.create.\#{rand(1...3)}"])
    end

    it "does not read dynamic only: or except: of a before_action with strict: false" do
      controller_source = <<~RUBY
        class EventsController < ApplicationController
          before_action(:set_title, only: [:create, some_call])

          def create
          end

          def show
          end

          private

          def set_title
            t(".title")
          end
        end
      RUBY
      occurrences = process_string(
        "app/controllers/events_controller.rb",
        controller_source,
        strict: false
      )
      expect(occurrences.map(&:first)).to match_array(%w[events.create.title events.show.title])
    end
  end

  describe "ruby visitor" do
    it "ignores controller behaviour" do
      source = <<~RUBY
        class EventsController
          before_action(:method_in_before_action1, only: :create)

          def create
            t('.relative_key')
            I18n.t("absolute_key", wha: 'ever')
            method_b
          end

          def method_b
            t('.error')
            t("absolute_error")
          end

          private

          def method_in_before_action1
            t('.before_action1')
            t("absolute_before_action1")
        end
      RUBY

      occurrences =
        process_string(
          "app/controllers/events_controller.rb",
          source,
          visitor: "ruby"
        )

      expect(occurrences.map(&:first).uniq).to match_array(
        %w[
          absolute_before_action1
          absolute_error
          absolute_key
        ]
      )
    end
  end

  describe "plural detection" do
    it "marks mailer subjects as non-plural, and default_i18n_subject by its interpolations" do
      source = <<~RUBY
        class UserMailer < ApplicationMailer
          def welcome_email
            mail(to: "a@example.com")
          end

          def count_email
            mail(subject: default_i18n_subject(count: 2))
          end

          def vars_email(vars)
            mail(subject: default_i18n_subject(vars))
          end
        end
      RUBY

      plurals = process_string("app/mailers/user_mailer.rb", source).to_h { |key, occ| [key, occ.plural] }
      expect(plurals).to eq(
        "user_mailer.welcome_email.subject" => false,
        "user_mailer.count_email.subject" => true,
        "user_mailer.vars_email.subject" => nil
      )
    end

    it "marks keys of other extensions as unknown" do
      extension = Class.new(I18n::Tasks::Scanners::PrismExtensions::Extension) do
        def messages = %i[cell_title]

        def match(node, _context)
          translation(literal_string(arguments(node).first.first))
        end
      end
      stub_const("CellTitleExtension", extension)
      results = Prism.parse("cell_title('cells.title')", **I18n::Tasks::Scanners::RubyScanner::PRISM_PARSE_OPTIONS)
      occurrences = I18n::Tasks::Scanners::RubyScanner.new(
        config: {prism: "rails", extensions: ["CellTitleExtension"]}
      ).send(:process_prism_results, "app/lib/a.rb", results)

      expect(occurrences.map { |key, occ| [key, occ.plural] }).to eq([["cells.title", nil]])
    end

    it "marks occurrence as plural when count: is passed" do
      source = <<~RUBY
        t('my_key', count: n)
      RUBY

      occurrences = process_string("app/views/example.html.erb", source)
      expect(occurrences).not_to be_empty
      key, occ = occurrences.first
      expect(key).to eq("my_key")
      expect(occ.plural).to be(true)
    end

    it "marks occurrence as non-plural when count: is not passed" do
      source = <<~RUBY
        t('my_key')
      RUBY

      occurrences = process_string("app/views/example.html.erb", source)
      expect(occurrences).not_to be_empty
      key, occ = occurrences.first
      expect(key).to eq("my_key")
      expect(occ.plural).to be(false)
    end

    it "marks occurrence as plural when count: is a variable" do
      source = <<~RUBY
        t('my_key', count: @count)
      RUBY

      occurrences = process_string("app/views/example.html.erb", source)
      expect(occurrences).not_to be_empty
      key, occ = occurrences.first
      expect(key).to eq("my_key")
      expect(occ.plural).to be(true)
    end

    it "marks occurrence as plural when count: is an integer" do
      source = <<~RUBY
        t('my_key', count: 5)
      RUBY

      occurrences = process_string("app/views/example.html.erb", source)
      expect(occurrences).not_to be_empty
      key, occ = occurrences.first
      expect(key).to eq("my_key")
      expect(occ.plural).to be(true)
    end

    it "marks occurrence as plural when count: is passed in an explicit hash" do
      occurrences = process_string("app/views/example.html.erb", "t('my_key', {count: n})")

      expect(occurrences.first.last.plural).to be(true)
    end

    it "marks occurrence as unknown when options are passed as a variable" do
      occurrences = process_string("app/views/example.html.erb", "t('my_key', options)")

      expect(occurrences.first.last.plural).to be_nil
    end

    it "marks occurrence as unknown when an option key is computed" do
      occurrences = process_string("app/views/example.html.erb", "t('my_key', option_name => n)")

      expect(occurrences.first.last.plural).to be_nil
    end

    it "builds dynamic percent strings from AST parts" do
      occurrences = process_string(
        "app/views/example.html.erb",
        <<~'RUBY',
          t(%Q{items.#{ {type: :book}[:type] }})
        RUBY
        strict: false
      )

      expect(occurrences.first.first).to eq("items.\#{ {type: :book}[:type] }")
    end

    it "keeps calls with count: whose key cannot be read out of the keys when not strict" do
      source = <<~RUBY
        t(key, count: n)
        t(:items, scope: scope, count: n)
        t(:label, scope: scope)
      RUBY

      expect(process_string("app/views/example.html.erb", source, strict: false)).to be_empty
    end

    describe "hints: keys that a call may look up with count: without using them" do
      def hints(source, strict: true)
        process_string("app/lib/a.rb", source, strict:).select { |_key, occ| occ.hint }
          .map { |key, occ| [key, occ.plural] }
      end

      it "records default: Symbol fallbacks, with the scope" do
        source = <<~RUBY
          t("nope", default: :items, count: 2)
          t("nope", default: [:"a.b", "Text", :c], scope: "shop", count: 2)
          t("nope", default: :ignored)
        RUBY

        expect(hints(source)).to eq([["items", true], ["shop.a.b", true], ["shop.c", true]])
      end

      it "records default: fallbacks in options passed as a Hash literal" do
        expect(hints(%(I18n.t("nope", {default: :items, scope: :shop, count: n})))).to eq([["shop.items", true]])
      end

      it "records relative default: fallbacks as Rails views resolve them, and as I18n reads them elsewhere" do
        occurrences = process_string("app/views/users/index.html.erb", %(t("x", default: :".sizes", count: 2)))

        expect(occurrences.select { |_key, occ| occ.hint }.map(&:first)).to eq(["users.index.sizes", "sizes"])
      end

      it "records a relative default: fallback of I18n.t without its leading dot, as I18n looks it up" do
        expect(hints(%(I18n.t("x", default: :".items", count: 2)))).to eq([["items", true]])
      end

      it "records interpolated Symbol default: fallbacks as dynamic keys" do
        expect(hints(%(t("x", default: :"\#{kind}_sizes", count: 2)))).to eq([["\#{kind}_sizes", true]])
      end

      it "records Array keys" do
        expect(hints("I18n.t([:items, :foo], count: 2)")).to eq([["items", true], ["foo", true]])
      end

      it "records the keys of calls on other receivers and through send" do
        source = <<~RUBY
          helpers.t("items", count: 2)
          view_context.translate(:labels, **opts)
          I18n.public_send(:t, "sizes", count: 2)
          ::I18n.t("own", count: 2)
          helpers.t("plain")
        RUBY

        expect(hints(source)).to eq([["items", true], ["labels", nil], ["sizes", true]])
      end

      it "records interpolated keys, strict or not" do
        source = <<~'RUBY'
          t("items.#{type}", count: 2)
          t("labels.#{type}")
        RUBY

        expect(hints(source)).to eq([["items.\#{type}", true]])
        expect(hints(source, strict: false)).to eq([["items.\#{type}", true]])
      end

      it "leaves out dynamic scopes" do
        source = <<~RUBY
          t("x", default: :items, scope: scope, count: 2)
        RUBY

        expect(hints(source)).to be_empty
      end
    end

    it "does not report calls whose key cannot be read when strict" do
      occurrences = process_string("app/views/example.html.erb", "t(key, count: n)")

      expect(occurrences).to be_empty
    end

    it "reads nested and variable interpolations as dynamic keys when not strict" do
      source = <<~'RUBY'
        t("items." "#{type}")
        t("items.#@kind")
      RUBY

      occurrences = process_string("app/views/example.html.erb", source, strict: false)

      expect(occurrences.map(&:first)).to eq(["items.\#{type}", "items.\#{@kind}"])
    end

    it "marks magic comment occurrences as unknown" do
      source = <<~RUBY
        # i18n-tasks-use t('my_key')
        dynamically_translate
      RUBY

      occurrences = process_string("app/views/example.html.erb", source)

      expect(occurrences.first.last.plural).to be_nil
    end

    it "marks trailing magic comment occurrences as unknown" do
      source = <<~RUBY
        def dynamic_label
          # i18n-tasks-use t('my_key')
        end
      RUBY

      occurrences = process_string("app/views/example.html.erb", source)

      expect(occurrences.first.last.plural).to be_nil
    end
  end

  def process_path(path, visitor: "rails")
    I18n::Tasks::Scanners::RubyScanner.new(config: {prism: visitor}).send(:scan_file, path)
  end

  def attached_comments(source)
    Tempfile.create(["magic_comments", ".rb"]) do |file|
      file.write(source)
      file.flush
      scanner = I18n::Tasks::Scanners::RubyScanner.new(config: {prism: "rails"})
      parse_results = nil
      allow(scanner).to receive(:process_prism_results).and_wrap_original do |original, path, results|
        parse_results = results
        original.call(path, results)
      end
      scanner.send(:scan_file, file.path)
      # Prism 2.0 attaches them to the statements, Prism 1.x to the first statement
      statements = parse_results.value.statements
      statements.comments + statements.body.first.comments
    end
  end

  def process_string(path, string, visitor: "rails", strict: true)
    results = Prism.parse(string, **I18n::Tasks::Scanners::RubyScanner::PRISM_PARSE_OPTIONS)
    I18n::Tasks::Scanners::RubyScanner.new(config: {prism: visitor, strict: strict}).send(
      :process_prism_results,
      path,
      results
    )
  end
end
