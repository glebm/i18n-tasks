# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Translate command" do
  delegate :run_cmd, :run_cmd_capture_stderr, to: :TestCodebase

  let(:config) { {base_locale: "en", locales: %w[en sv ru ja]} }
  # Each call to the backend: the source locale, the backend and the keys sent.
  let(:requests) { [] }
  let(:locale_data) do
    {
      "en" => {
        "cart" => {"title" => "Basket", "items" => {"one" => "%{count} item", "other" => "%{count} items"}},
        "checkout" => {"pay" => "Pay"},
        "only_in_en" => "New"
      },
      "sv" => {
        "cart" => {"title" => "Kundvagn", "items" => {"one" => "%{count} sak", "other" => "%{count} saker"}},
        "checkout" => {"pay" => "Betala"}
      },
      "ru" => {
        "cart" => {
          "title" => "Корзина",
          "items" => {"one" => "один", "few" => "несколько", "many" => "много", "other" => "другое"}
        },
        "checkout" => {"pay" => "Оплатить"}
      },
      "ja" => {
        "cart" => {"title" => "カート", "items" => {"other" => "%{count}個"}},
        "checkout" => {"pay" => "支払う"}
      }
    }
  end

  around do |ex|
    TestCodebase.setup(
      "config/i18n-tasks.yml" => config.to_yaml,
      **locale_data.to_h { |locale, data| ["config/locales/#{locale}.yml", {locale => data}.to_yaml] }
    )
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  # A fake backend: prefixes each value with the locale it was translated to.
  before do
    allow_any_instance_of(I18n::Tasks::BaseTask).to receive(:translate_forest) do |_task, forest, from:, backend:| # rubocop:disable RSpec/AnyInstance
      requests << {from: from, backend: backend, keys: forest.key_names(root: true)}
      I18n::Tasks::Data::Tree::Siblings.from_flat_pairs(
        forest.key_values(root: true).map { |key, value| [key, "#{key.split(".").first}:#{value}"] }
      )
    end
  end

  def locale_file(locale)
    YAML.load_file("config/locales/#{locale}.yml")[locale]
  end

  it "requires a pattern" do
    expect { run_cmd "translate", "-y" }.to raise_error(I18n::Tasks::CommandError, /-p/)
    expect(requests).to be_empty
  end

  it "overwrites the values of the matching keys in every other locale" do
    run_cmd "translate", "-y", "-p", "cart.title", "-b", "deepl"

    expect(requests.last).to eq(from: "en", backend: :deepl, keys: %w[ja.cart.title ru.cart.title sv.cart.title])
    expect(locale_file("sv")["cart"]["title"]).to eq "sv:Basket"
    expect(locale_file("ru")["cart"]["title"]).to eq "ru:Basket"
    expect(locale_file("sv")["checkout"]["pay"]).to eq "Betala"
    expect(locale_file("sv")["cart"]["items"]["one"]).to eq "%{count} sak"
    expect(locale_file("en")["cart"]["title"]).to eq "Basket"
  end

  it "selects every key under a parent key, adding the ones that are missing" do
    run_cmd "translate", "sv", "-y", "-p", "{cart,only_in_en}"

    expect(locale_file("sv")).to eq(
      "cart" => {"title" => "sv:Basket", "items" => {"one" => "sv:%{count} item", "other" => "sv:%{count} items"}},
      "checkout" => {"pay" => "Betala"},
      "only_in_en" => "sv:New"
    )
  end

  it "translates only to the given locales, never to the source locale" do
    run_cmd "translate", "-l", "sv,en", "-y", "-p", "checkout.*"

    expect(requests.last[:keys]).to eq %w[sv.checkout.pay]
    expect(locale_file("ru")["checkout"]["pay"]).to eq "Оплатить"
  end

  it "translates from another locale with --from" do
    run_cmd "translate", "ja", "-f", "sv", "-y", "-p", "checkout.pay"

    expect(requests.last).to include(from: "sv", keys: %w[ja.checkout.pay])
    expect(locale_file("ja")["checkout"]["pay"]).to eq "ja:Betala"
  end

  it "keeps to the plural forms that a locale has, and warns about the ones it cannot translate" do
    stderr = run_cmd_capture_stderr "translate", "ru", "ja", "-y", "-p", "cart.items"

    expect(requests.last[:keys]).to eq %w[ru.cart.items.one ru.cart.items.other ja.cart.items.other]
    expect(locale_file("ja")["cart"]["items"]).to eq("other" => "ja:%{count} items")
    expect(locale_file("ru")["cart"]["items"]).to eq(
      "one" => "ru:%{count} item", "few" => "несколько", "many" => "много", "other" => "ru:%{count} items"
    )
    expect(stderr).to include("ru.cart.items.few, ru.cart.items.many")
  end

  context "with ignore_missing" do
    let(:config) { {base_locale: "en", locales: %w[en sv ru ja], ignore_missing: {"sv" => ["checkout.*"]}} }

    it "leaves out the keys that translate-missing would leave out for the locale" do
      run_cmd "translate", "sv", "ru", "-y", "-p", "checkout.*"

      expect(requests.last[:keys]).to eq %w[ru.checkout.pay]
      expect(locale_file("sv")["checkout"]["pay"]).to eq "Betala"
    end
  end

  it "sends the selected values through the backend" do
    translator = I18n::Tasks::Translators::GoogleTranslator
    allow_any_instance_of(I18n::Tasks::BaseTask).to receive(:translate_forest).and_call_original # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(translator).to receive(:api_key).and_return("key") # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(translator).to receive(:translate) do |_translator, texts:, to:, **| # rubocop:disable RSpec/AnyInstance
      texts.map { |text| "#{to.upcase} #{text}" }
    end
    run_cmd "translate", "ru", "-y", "-p", "cart", "-b", "google"

    expect(locale_file("ru")["cart"]).to eq(
      "title" => "RU Basket",
      "items" => {"one" => "RU %{count} item", "few" => "несколько", "many" => "много", "other" => "RU %{count} items"}
    )
  end

  it "reports when no key matches" do
    stderr = run_cmd_capture_stderr "translate", "-y", "-p", "nope.*"

    expect(stderr).to include("No keys in en match nope.*")
    expect(requests).to be_empty
  end

  it "shows the keys and changes nothing unless confirmed" do
    allow_any_instance_of(I18n::Tasks::Commands).to receive(:agree).and_return(false) # rubocop:disable RSpec/AnyInstance
    stderr = run_cmd_capture_stderr "translate", "sv", "-p", "cart.title"

    expect(stderr).to include("1 value will be translated from en into sv")
    expect(requests).to be_empty
    expect(locale_file("sv")["cart"]["title"]).to eq "Kundvagn"
  end
end
