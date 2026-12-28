# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/translators/watsonx_translator"

RSpec.describe "watsonx Translation" do
  let(:task) { I18n::Tasks::BaseTask.new }

  it "sends the texts as strings, with their interpolations" do
    task.config = {translation: {watsonx_api_key: "key", watsonx_project_id: "project"}}
    client = instance_double(WatsonxClient)
    allow(WatsonxClient).to receive(:new).and_return(client)
    input = nil
    allow(client).to receive(:generate_text) do |**options|
      input = options[:input]
      {"results" => [{"generated_text" => ["¡Hola, %{user}!"].to_json}]}
    end
    forest = I18n::Tasks::Data::Tree::Siblings.from_nested_hash("es" => {"common" => {"hello" => "Hello, %{user}!"}})

    result = silence_stderr { task.translate_forest(forest, from: "en", backend: :watsonx) }

    expect(input).to include('["Hello, %{user}!"]')
    expect(result.to_hash).to eq("es" => {"common" => {"hello" => "¡Hola, %{user}!"}})
  end

  it "says so when the model answers with more texts than it was sent" do
    task.config = {translation: {watsonx_api_key: "key", watsonx_project_id: "project"}}
    client = instance_double(WatsonxClient)
    allow(WatsonxClient).to receive(:new).and_return(client)
    allow(client).to receive(:generate_text).and_return("results" => [{"generated_text" => %w[Hola Adiós].to_json}])
    forest = I18n::Tasks::Data::Tree::Siblings.from_nested_hash("es" => {"hello" => "Hello"})

    expect { task.translate_forest(forest, from: "en", backend: :watsonx) }
      .to output(/Expected 1 translations, got 2/).to_stderr
  end
end
