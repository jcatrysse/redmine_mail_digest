# frozen_string_literal: true

require_relative '../rails_helper'

# The Digest Rules live in the project settings only. Either digest permission
# opens Project > Settings, and nothing in it but the Digest Rules tab.
RSpec.describe ProjectsController, type: :controller do
  render_views

  let(:project) { create(:project, is_public: false, name: 'Digest settings') }
  let(:user) { create(:user) }
  let!(:rule) { create(:issue_digest_rule, project: project, created_by: user, name: 'Weekly digest') }

  before do
    allow_any_instance_of(User).to receive(:deliver_security_notification)
    project.enabled_modules.create!(name: 'issue_digest') unless project.module_enabled?(:issue_digest)
    @request.session[:user_id] = user.id
  end

  def member_with(*permissions)
    role = Role.create!(name: "Digest_#{SecureRandom.hex(4)}", permissions: permissions)
    Member.create!(principal: user, project: project, roles: [role])
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def tab_ids
    page.css('.tabs a[id^=tab-]').map { |a| a['id'] }
  end

  context 'with view_digest_rules alone' do
    before { member_with(:view_digest_rules) }

    it 'shows the Digest Rules tab and no other' do
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(response).to have_http_status(:ok)
      expect(tab_ids).to eq(['tab-digest_rules'])
      expect(page.css('.tab-content').map { |t| t['id'] }).to eq(['tab-content-digest_rules'])
      expect(page.at_css('#digest-rules-settings').text).to include('Weekly digest')
    end

    it 'marks Settings and the tab as current, without a menu entry of its own' do
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(page.css('#main-menu a.selected').map { |a| a['class'] }).to eq(['settings selected'])
      expect(page.at_css('#tab-digest_rules')['class']).to eq('selected')
      expect(page.css('#main-menu a.issue-digest-rules')).to be_empty
    end

    it 'offers no action that needs manage_digest_rules' do
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(page.css('#digest-rules-settings .icon-time').size).to eq(1)
      expect(page.css('#digest-rules-settings').css('.icon-add, .icon-edit, .icon-lock, .icon-del')).to be_empty
    end

    # As core's lists: the name left, no nodata block inside a cell, and a
    # scrollbar when the table is wider than the page.
    it 'lists a rule that has not run yet readably' do
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(page.css('#digest-rules-settings td.name').map { |td| td.text.strip }).to eq(['Weekly digest'])
      expect(page.at_css('#digest-rules-settings tbody').text).to include('No runs recorded yet')
      expect(page.css('#digest-rules-settings table .nodata')).to be_empty
      expect(page.css('#digest-rules-settings .autoscroll > table.list').size).to eq(1)
    end

    it 'does not open another tab by its name' do
      %w[info members issues versions categories repositories boards activities].each do |tab|
        get :settings, params: { id: project.identifier, tab: tab }
        expect(tab_ids).to eq(['tab-digest_rules']), "tab=#{tab} shows #{tab_ids.inspect}"
      end
    end

    it 'does not edit or update the project' do
      get :settings, params: { id: project.identifier }
      expect(response).to have_http_status(:ok)
      get :edit, params: { id: project.identifier }
      expect(response).to have_http_status(:forbidden)
      patch :update, params: { id: project.identifier, project: { name: 'Changed' } }
      expect(response).to have_http_status(:forbidden)
      expect(project.reload.name).to eq('Digest settings')
    end

    it 'still shows the rules once the project is closed' do
      project.close
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(response).to have_http_status(:ok)
      expect(tab_ids).to eq(['tab-digest_rules'])
      expect(page.at_css('#digest-rules-settings').text).to include('Weekly digest')
    end

    it 'refuses the page with the module off, and drops Settings from the menu' do
      get :show, params: { id: project.identifier }
      expect(page.css('#main-menu a.settings').size).to eq(1)

      project.enabled_modules.where(name: 'issue_digest').destroy_all
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(response).to have_http_status(:forbidden)
      get :show, params: { id: project.identifier }
      expect(response).to have_http_status(:ok)
      expect(page.css('#main-menu a.settings')).to be_empty
    end
  end

  it 'keeps the other settings of a user with another settings permission when the module is off' do
    member_with(:view_digest_rules, :manage_digest_rules, :manage_versions)
    project.enabled_modules.where(name: 'issue_digest').destroy_all
    get :settings, params: { id: project.identifier }
    expect(response).to have_http_status(:ok)
    expect(tab_ids).to eq(['tab-versions'])
    expect(page.css('#main-menu a.settings').size).to eq(1)
  end

  context 'with manage_digest_rules' do
    before { member_with(:view_digest_rules, :manage_digest_rules) }

    # Redmine 6+ dropped the icon-* background images: without an SVG sprite
    # inside, the action links render without an icon.
    it 'draws the action icons as SVG sprites' do
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(tab_ids).to eq(['tab-digest_rules'])
      %w[icon-add icon-time icon-edit icon-lock icon-del].each do |css|
        expect(page.css("#digest-rules-settings .#{css} svg use").size).to be >= 1, "no SVG icon in .#{css}"
      end
    end

    it 'offers no action on the rules of a closed project' do
      project.close
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(tab_ids).to eq(['tab-digest_rules'])
      expect(page.css('#digest-rules-settings .icon-time').size).to eq(1)
      expect(page.css('#digest-rules-settings').css('.icon-add, .icon-edit, .icon-lock, .icon-del')).to be_empty
    end
  end

  context 'with manage_digest_rules alone' do
    before { member_with(:manage_digest_rules) }

    it 'shows the rules with their actions' do
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(tab_ids).to eq(['tab-digest_rules'])
      expect(page.at_css('#digest-rules-settings').text).to include('Weekly digest')
      %w[icon-add icon-time icon-edit icon-lock icon-del].each do |css|
        expect(page.css("#digest-rules-settings .#{css}").size).to be >= 1, "no .#{css}"
      end
    end

    it 'shows the rules of a closed project without actions' do
      project.close
      get :settings, params: { id: project.identifier, tab: 'digest_rules' }
      expect(tab_ids).to eq(['tab-digest_rules'])
      expect(page.css('#digest-rules-settings').css('.icon-add, .icon-edit, .icon-lock, .icon-del')).to be_empty
    end
  end

  # As in Redmine without the plugin.
  it 'refuses a project manager the settings of a closed project' do
    member_with(:edit_project, :manage_members, :manage_versions)
    project.close
    get :settings, params: { id: project.identifier }
    expect(response).to have_http_status(:forbidden)
    patch :update, params: { id: project.identifier, project: { name: 'Changed' } }
    expect(response).to have_http_status(:forbidden)
  end
end
