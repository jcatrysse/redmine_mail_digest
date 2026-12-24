# frozen_string_literal: true

require_relative '../rails_helper'

# Every text of a digest mail comes from the locales, in every language the
# plugin ships. The keys are read from the code, so a new one counts at once.
RSpec.describe 'digest mail texts' do
  root      = File.expand_path('../..', __dir__)
  templates = Dir[File.join(root, 'app/views/issue_digest_mailer/*.erb')]
  sources   = templates + [File.join(root, 'app/mailers/issue_digest_mailer.rb'),
                           File.join(root, 'app/services/issue_digest/digest_sender.rb')]
  keys      = sources.flat_map { |f| File.read(f).scan(/redmine_mail_digest\.mailer\.\w+/) }.uniq
  locales   = Dir[File.join(root, 'config/locales/*.yml')].sort

  it 'finds the templates, the keys and the languages' do
    expect(templates.size).to eq(3)
    expect(keys.size).to be >= 20
    expect(locales.map { |f| File.basename(f, '.yml') }).to include('en', 'nl', 'fr', 'de', 'es')
  end

  locales.each do |file|
    it "has every text in #{File.basename(file)}" do
      texts = YAML.safe_load_file(file).values.first
      missing = keys.reject { |key| texts.dig(*key.split('.')).present? }
      expect(missing).to eq([])
    end
  end

  templates.each do |file|
    it "has no fixed text in #{File.basename(file)}" do
      text = File.read(file).gsub(/<%.*?%>/m, '').gsub(%r{<style>.*?</style>}m, '').gsub(/<[^>]*>/m, '')
      expect(text.scan(/[[:alpha:]]+/)).to eq([])
    end
  end
end
