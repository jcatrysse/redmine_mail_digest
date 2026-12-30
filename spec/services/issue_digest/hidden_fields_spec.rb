# frozen_string_literal: true

require_relative '../../rails_helper'

# The digest shows each recipient the fields of the issue page, no others. With
# redmine_issue_field_visibility installed its own settings hide them, without
# it the two methods it adds to an issue are stubbed.
RSpec.describe IssueDigest::DigestSender, 'fields hidden from the recipient', type: :service do
  let(:project)  { create(:project, is_public: true) }
  let(:status)   { create(:issue_status, name: "Open_#{SecureRandom.hex(4)}", is_closed: false) }
  let(:tracker)  { create(:tracker, name: 'Digest task', default_status: status).tap { |t| project.trackers << t } }
  let(:urgent)   { create(:issue_priority, name: 'Topmost') }
  let(:low)      { create(:issue_priority, name: 'Lowest') }
  let(:reader)   { member('Digest reader') }
  let(:planner)  { member('Digest planner') }
  let(:rule)     { create(:issue_digest_rule, project: project, group_by: 'none') }
  let!(:late) do
    make_issue(subject: 'Late one', priority: urgent, start_date: '2020-01-02', due_date: '2020-02-03')
  end
  let!(:later) do
    make_issue(subject: 'Later one', priority: low, start_date: '2020-03-04', due_date: '2020-04-05')
  end

  before do
    allow_any_instance_of(User).to receive(:deliver_security_notification)
    allow_any_instance_of(Issue).to receive(:add_auto_watcher)
    allow(Setting).to receive(:host_name).and_return('redmine.example.com')
  end

  def member(name)
    role = Role.create!(name: name, permissions: [:view_issues, :view_issue_description], assignable: true)
    create(:user, firstname: name, language: 'en').tap do |user|
      Member.create!(principal: user, project: project, roles: [role])
    end
  end

  def make_issue(attrs)
    create(:issue, { project: project, tracker: tracker, status: status, author: planner, assigned_to: planner }.merge(attrs))
  end

  def hide(fields, from:, project: self.project)
    if Issue.method_defined?(:with_hidden_core_fields_for_user)
      role = from.roles_for_project(project).first
      allow(Setting).to receive(:plugin_redmine_issue_field_visibility)
        .and_return('hiddenfields' => { role.id.to_s => fields.index_with('1') })
      return
    end

    viewer = nil
    Issue.define_method(:with_hidden_core_fields_for_user) do |user, &block|
      viewer = user
      block.call
    ensure
      viewer = nil
    end
    allow_any_instance_of(Issue).to receive(:disabled_core_fields) do |issue|
      viewer == from && issue.project_id == project.id ? fields : []
    end
    @stubbed = true
  end

  after { Issue.remove_method(:with_hidden_core_fields_for_user) if @stubbed }

  # The mails sent, by recipient
  def mails_to(*users)
    recipients = users.map { |user| IssueDigest::RecipientResolver::Recipient.new(user: user, modes: Set[:broad]) }
    allow_any_instance_of(IssueDigest::RecipientResolver).to receive(:recipients).and_return(recipients)
    ActionMailer::Base.deliveries.clear
    expect(described_class.new(rule).send.status).to eq('success')
    ActionMailer::Base.deliveries.index_by { |mail| mail.to.first }.values_at(*users.map(&:mail))
  end

  def text(mail)
    mail.text_part.body.decoded.gsub("\r\n", "\n")
  end

  def table(mail)
    Nokogiri::HTML5(mail.html_part.body.decoded).css('tr').map { |row| row.css('th, td').map(&:text) }
  end

  def groups(mail)
    [Nokogiri::HTML5(mail.html_part.body.decoded).css('h3').map(&:text), text(mail).scan(/^--- (.*) ---$/).flatten]
  end

  all_fields = %w[priority_id assigned_to_id start_date due_date]

  %w[none tracker].each do |group_by|
    it "leaves them out of the mail of that recipient only, grouped by #{group_by}" do
      rule.update!(group_by: group_by)
      hide(all_fields, from: reader)
      hidden, shown = mails_to(reader, planner)

      expect(table(hidden).first).to eq(%w[# Tracker Subject Status Updated])
      expect(table(hidden).drop(1).map(&:size)).to eq([5, 5])
      expect(hidden.html_part.body.decoded).not_to match(/Topmost|Digest planner|2020|class="(overdue|priority)/)
      expect(text(hidden)).not_to match(/Priority|Assignee|Start date|Due date|Topmost|Digest planner|2020/)
      expect(text(hidden)).to include("Status: #{status.name}")

      expect(table(shown).first).to eq(['#', 'Tracker', 'Subject', 'Status', 'Priority', 'Assignee', 'Start date', 'Due date', 'Updated'])
      expect(table(shown).second).to include('Topmost', planner.name, '01/02/2020', '02/03/2020')
      expect(text(shown)).to include('Priority: Topmost', "Assignee: #{planner.name}", 'Start date: 01/02/2020', 'Due date: 02/03/2020')
    end
  end

  all_fields.each do |field|
    it "leaves out #{field} alone" do
      hide([field], from: reader)
      heading = { 'priority_id' => 'Priority', 'assigned_to_id' => 'Assignee', 'start_date' => 'Start date', 'due_date' => 'Due date' }
      hidden, shown = mails_to(reader, planner)

      expect(table(shown).first - table(hidden).first).to eq([heading[field]])
      labels = heading.values.select { |label| text(hidden).include?("#{label}: ") }
      expect(labels).to eq(heading.values - [heading[field]])
    end
  end

  { 'priority' => 'priority_id', 'assignee' => 'assigned_to_id' }.each do |group_by, field|
    it "does not group by #{group_by} for a recipient who does not see it" do
      rule.update!(group_by: group_by)
      hide([field], from: reader)
      hidden, shown = mails_to(reader, planner)

      expect(groups(hidden)).to eq([[], []])
      expect(text(hidden)).to include('Late one', 'Later one')
      expect(groups(shown).map(&:size)).to eq(group_by == 'priority' ? [2, 2] : [1, 1])
    end
  end

  { 'version' => 'fixed_version_id', 'category' => 'category_id' }.each do |group_by, field|
    it "does not group by #{group_by} for a recipient who does not see it" do
      Issue.where(id: late.id).update_all(
        fixed_version_id: Version.create!(project: project, name: 'Release Z').id,
        category_id: IssueCategory.create!(project: project, name: 'Release Z').id
      )
      rule.update!(group_by: group_by)
      hide([field], from: reader)
      hidden, shown = mails_to(reader, planner)

      expect(text(hidden)).not_to include('Release Z')
      expect(groups(hidden)).to eq([[], []])
      expect(groups(shown).first).to include('Release Z (1)')
    end
  end

  # Another project, another role: the field is hidden in one of the two only
  it 'keeps the issues where it is hidden apart, in a group and in the table' do
    other = create(:project, is_public: true, parent_id: project.id)
    project.reload
    role = Role.create!(name: 'Digest guest', permissions: [:view_issues, :view_issue_description])
    Member.create!(principal: reader, project: other, roles: [role])
    make_issue(project: other, subject: 'Elsewhere', priority: urgent, assigned_to: nil, due_date: '2020-01-31')
    rule.update!(group_by: 'priority', include_subprojects: true)
    hide(%w[priority_id due_date], from: reader, project: other)
    hidden, shown = mails_to(reader, planner)

    expect(groups(hidden)).to eq([['Topmost (1)', 'Lowest (1)', '(blank) (1)']] * 2)
    row = table(hidden).find { |cells| cells.include?('Elsewhere') }
    expect(row.values_at(4, 7)).to eq(['', ''])
    expect(table(hidden).map(&:size).uniq).to eq([9])
    expect(text(hidden)).not_to include('01/31/2020')
    expect(groups(shown)).to eq([['Topmost (2)', 'Lowest (1)']] * 2)
  end

  it 'does not order by a due date the recipient does not see' do
    first = make_issue(subject: 'Made last', priority: low, due_date: '2020-01-01')
    hide(%w[due_date], from: reader)
    hidden, shown = mails_to(reader, planner)

    expect(table(hidden).drop(1).map(&:first)).to eq([late, later, first].map { |issue| "##{issue.id}" })
    expect(table(shown).drop(1).map(&:first)).to eq([first, late, later].map { |issue| "##{issue.id}" })
  end

  it 'does not choose the issues of a full digest by a due date the recipient does not see' do
    make_issue(subject: 'Made last', priority: low, due_date: '2020-01-01')
    allow_any_instance_of(described_class).to receive(:max_issues_per_email).and_return(1)
    hide(%w[due_date], from: reader)
    hidden, shown = mails_to(reader, planner)

    expect([hidden, shown].map { |mail| table(mail).drop(1).map(&:third) }).to eq([['Late one'], ['Made last']])
  end

  it 'leaves out a field switched off for the tracker, as the issue page does' do
    tracker.update!(core_fields: Tracker::CORE_FIELDS - %w[start_date])
    mail = mails_to(planner).first

    expect(table(mail).first).not_to include('Start date')
    expect(text(mail)).not_to include('Start date')
    expect(text(mail)).to include('Priority: Topmost')
  end
end
