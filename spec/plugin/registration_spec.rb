# frozen_string_literal: true

require_relative '../rails_helper'

RSpec.describe 'redmine_mail_digest registration' do
  let(:project) do
    p = create(:project, is_public: false)
    p.enabled_modules.create!(name: 'issue_digest') unless p.module_enabled?(:issue_digest)
    p
  end
  let(:user) { create(:user) }

  before { allow_any_instance_of(User).to receive(:deliver_security_notification) }

  def member_with(*permissions)
    role = Role.create!(name: "Digest_#{SecureRandom.hex(4)}", permissions: permissions)
    Member.create!(principal: user, project: project, roles: [role])
    user.reload
  end

  it 'has no project menu entry: the rules live in the project settings' do
    names = Redmine::MenuManager.items(:project_menu).map(&:name)
    expect(names).to include(:settings)
    expect(names).not_to include(:issue_digest_rules)
  end

  describe 'the rule pages' do
    let(:rules_url) { { controller: 'issue_digest_rules', action: 'index' } }

    it 'are allowed with view_digest_rules alone' do
      member_with(:view_issues, :view_digest_rules)
      expect(user.allowed_to?(rules_url, project)).to be(true)
    end

    it 'are not allowed without view_digest_rules' do
      member_with(:view_issues)
      expect(user.allowed_to?(rules_url, project)).to be(false)
    end

    it 'are not allowed when the module is off' do
      member_with(:view_issues, :view_digest_rules)
      project.enabled_modules.where(name: 'issue_digest').destroy_all
      expect(user.allowed_to?(rules_url, project.reload)).to be(false)
    end
  end

  # The rules live in a tab of the project settings, so each digest permission
  # must open that page, as core's manage_categories does.
  describe 'the digest permissions and the project settings' do
    let(:settings_url) { { controller: 'projects', action: 'settings' } }

    it 'manage_digest_rules opens them' do
      member_with(:view_digest_rules, :manage_digest_rules)
      expect(user.allowed_to?(settings_url, project)).to be(true)
    end

    it 'view_digest_rules alone opens them' do
      member_with(:view_issues, :view_digest_rules)
      expect(user.allowed_to?(settings_url, project)).to be(true)
    end
  end
end
