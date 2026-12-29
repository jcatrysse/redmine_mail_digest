# frozen_string_literal: true

require_relative 'spec_helper'
require 'yaml'

RSpec.describe 'the locale files' do
  def texts(locale)
    flatten(YAML.load_file(File.expand_path("../config/locales/#{locale}.yml", __dir__))[locale])
  end

  def flatten(tree, prefix = nil)
    tree.each_with_object({}) do |(key, value), all|
      path = [prefix, key].compact.join('.')
      value.is_a?(Hash) ? all.merge!(flatten(value, path)) : all[path] = value.to_s
    end
  end

  %w[nl fr de es].each do |locale|
    it "has every English text in #{locale}, with its interpolations" do
      names = ->(text) { text.to_s.scan(/%\{\w+\}/).uniq.sort }
      translated = texts(locale)
      wrong = texts('en').reject { |key, text| translated.key?(key) && names[text] == names[translated[key]] }

      expect(wrong.keys).to eq([])
    end
  end

  # Words that are not the term of Redmine, or not the term the other texts use
  { 'fr' => /\bissues?\b|overdue/i, 'de' => /\bIssues?\b|overdue/i, 'es' => /incidencia|overdue/i }.each do |locale, words|
    it "uses one word for every term in #{locale}" do
      expect(texts(locale).select { |_, text| text.match?(words) }).to eq({})
    end
  end

  it 'has a text for the module and its permissions' do
    keys = %w[permission_view_digest_rules permission_manage_digest_rules project_module_issue_digest]

    expect(keys - texts('en').keys).to eq([])
  end
end
