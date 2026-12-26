# frozen_string_literal: true

require_relative '../rails_helper'

RSpec.describe IssueDigestMailer, type: :mailer do
  # ------------------------------------------------------------------
  # Setup
  # ------------------------------------------------------------------
  let!(:project)   { create(:project, is_public: true, name: 'My Project', identifier: 'my-project') }
  let!(:user)      { create(:user, admin: true, mail: 'recipient@example.com') }
  let!(:open_st)   { create(:issue_status, name: "Open_#{SecureRandom.hex(4)}", is_closed: false) }
  let!(:tracker)   { t = create(:tracker, default_status: open_st); project.trackers << t; t }
  let!(:priority)  { IssuePriority.find_by(name: 'High') || create(:issue_priority, name: 'High', is_default: true) }
  let!(:role)      { Role.create!(name: "DigestMailerRole_#{SecureRandom.hex(4)}", permissions: [:view_issues]) }

  # Redmine validates that `assigned_to` is a member of the project (and that
  # the member has permission to be assigned issues). Tests that assign an
  # issue to a user must first call add_member for that user.
  def add_member(u, proj = project, r = role)
    Member.create!(principal: u, project: proj, roles: [r])
  end
  let(:rule) do
    create(:issue_digest_rule,
           project: project,
           name: 'Daily open issues',
           email_subject: nil,
           email_intro: nil,
           group_by: 'none',
           send_empty: true)
  end

  before do
    # Stub Setting.mail_from / host_name / protocol so we have deterministic values
    # in tests; preserve other Setting reads via and_call_original on unmatched names.
    allow(Setting).to receive(:mail_from).and_return('redmine@example.com')
    allow(Setting).to receive(:host_name).and_return('redmine.example.com')
    allow(Setting).to receive(:protocol).and_return('https')

    # Suppress noisy Redmine user/issue side effects (consistent with other specs).
    allow_any_instance_of(User).to receive(:deliver_security_notification)
    allow_any_instance_of(Issue).to receive(:add_auto_watcher)
  end

  def make_issue(attrs = {})
    create(:issue, { project: project, tracker: tracker, priority: priority,
                     status: open_st, author: user }.merge(attrs))
  end

  # Empty-issues + send_empty=false is NOT tested here because DigestSender
  # explicitly skips that case and never calls the mailer. See
  # app/services/issue_digest/digest_sender.rb #deliver_to.

  # ------------------------------------------------------------------
  # Envelope (to / from / subject)
  # ------------------------------------------------------------------
  describe 'envelope' do
    let(:issues) { [make_issue(subject: 'First issue')] }
    let(:mail)   { described_class.digest_email(rule, user, issues, nil) }

    it 'sends to the recipient user' do
      expect(mail.to).to eq([user.mail])
    end

    it 'sends from the configured Setting.mail_from' do
      expect(mail.from).to eq(['redmine@example.com'])
    end

    # Same as Redmine's own Mailer: out-of-office and auto-reply systems must
    # not answer a digest (RFC 3834; Exchange honours X-Auto-Response-Suppress).
    it 'marks the mail as auto-generated' do
      expect(mail['Auto-Submitted'].to_s).to eq('auto-generated')
      expect(mail['X-Auto-Response-Suppress'].to_s).to eq('All')
    end

    it 'uses the default subject template when email_subject is blank' do
      expect(mail.subject).to eq("[My Project] Daily open issues — #{Date.current.strftime('%Y-%m-%d')}")
    end
  end

  describe 'custom subject template' do
    let(:issues) { [make_issue, make_issue] }

    it 'substitutes {project}, {rule_name}, {date}, {issues_count} tokens' do
      rule.update!(email_subject: 'Digest {project} / {rule_name} on {date} ({issues_count})')
      mail = described_class.digest_email(rule, user, issues, nil)
      expect(mail.subject).to eq("Digest My Project / Daily open issues on #{Date.current.strftime('%Y-%m-%d')} (2)")
    end

    it 'does not evaluate ERB / format strings in the subject template (no dynamic eval)' do
      # Tokens that look like code must be treated as literal text.
      rule.update!(email_subject: '<%= 7*7 %> %{evil} {unknown_token}')
      mail = described_class.digest_email(rule, user, issues, nil)
      # The string is left untouched except for explicitly allowlisted tokens.
      expect(mail.subject).to include('<%= 7*7 %>')
      expect(mail.subject).to include('%{evil}')
      expect(mail.subject).to include('{unknown_token}')
    end

    it 'truncates very long subjects to 255 characters' do
      # The DB column is varchar(255) so we can't store an over-length template;
      # stub the accessor to simulate one (e.g. after token expansion).
      allow(rule).to receive(:email_subject).and_return('A' * 300)
      mail = described_class.digest_email(rule, user, issues, nil)
      expect(mail.subject.length).to eq(255)
    end
  end

  # ------------------------------------------------------------------
  # Multipart structure
  # ------------------------------------------------------------------
  describe 'multipart' do
    let(:issues) { [make_issue] }
    let(:mail)   { described_class.digest_email(rule, user, issues, nil) }

    it 'is multipart with both text/plain and text/html parts' do
      expect(mail).to be_multipart
      mime_types = mail.parts.map(&:mime_type)
      expect(mime_types).to include('text/plain')
      expect(mime_types).to include('text/html')
    end

    it 'is deliverable via deliver_now' do
      expect { mail.deliver_now }.not_to raise_error
    end
  end

  # ------------------------------------------------------------------
  # HTML body
  # ------------------------------------------------------------------
  describe 'HTML body' do
    let!(:assignee) do
      u = create(:user, firstname: 'Carol', lastname: 'Developer')
      add_member(u)
      u
    end
    let!(:issue) do
      make_issue(subject: 'Login fails after reset',
                 assigned_to: assignee,
                 due_date: 5.days.from_now.to_date)
    end
    let!(:unassigned_issue) do
      make_issue(subject: 'Orphan ticket')
    end
    let(:mail) { described_class.digest_email(rule, user, [issue, unassigned_issue], nil) }
    let(:html) { mail.html_part.body.to_s }

    it 'includes the issue id, subject, status, priority and assignee' do
      expect(html).to include("##{issue.id}")
      expect(html).to include('Login fails after reset')
      expect(html).to include(open_st.name)
      expect(html).to include('High')
      expect(html).to include('Carol Developer')
    end

    it 'includes a link to each issue using Setting.protocol/host_name' do
      expect(html).to include("https://redmine.example.com/issues/#{issue.id}")
    end

    it 'renders "Unassigned" when the issue has no assignee' do
      expect(html).to include('Unassigned')
    end

    it 'renders the formatted due date' do
      expect(html).to include(I18n.l(issue.due_date))
    end

    it 'renders the project heading' do
      expect(html).to include('My Project')
      expect(html).to include('Daily open issues')
    end

    it 'renders the manage-settings footer link' do
      project.enabled_modules.create!(name: 'issue_digest')
      expect(html).to include('https://redmine.example.com/projects/my-project/settings?tab=digest_rules')
      expect(html).to include('Manage digest settings')
    end
  end

  # ------------------------------------------------------------------
  # Footer link: only for a recipient who may see the rules
  # ------------------------------------------------------------------
  describe 'manage-settings footer link per recipient' do
    let(:recipient) { create(:user) }
    let(:mail)      { described_class.digest_email(rule, recipient, [], nil) }
    let(:parts)     { [mail.html_part.body.to_s, mail.text_part.body.to_s] }

    before { project.enabled_modules.create!(name: 'issue_digest') }

    def member_with(*permissions, proj: project)
      add_member(recipient, proj, Role.create!(name: "Footer_#{SecureRandom.hex(4)}", permissions: permissions))
    end

    %i[view_digest_rules manage_digest_rules].each do |permission|
      it "is in both parts with #{permission}" do
        member_with(:view_issues, permission)
        expect(parts).to all(include('/projects/my-project/settings?tab=digest_rules'))
        expect(parts).to all(include('Manage digest settings'))
      end
    end

    it 'is in neither part without a digest permission, the rest of the footer stays' do
      member_with(:view_issues, :edit_project)
      parts.each do |part|
        expect(part).not_to include('tab=digest_rules')
        expect(part).not_to include('Manage digest settings')
        expect(part).to include('You received this digest because you are a member of My Project.')
      end
      expect(mail.text_part.body.to_s).to match(/member of My Project\.\r?\n\S/)
    end

    it 'does not count a digest permission in another project' do
      member_with(:view_issues)
      other = create(:project)
      other.enabled_modules.create!(name: 'issue_digest')
      member_with(:view_digest_rules, proj: other)
      parts.each { |part| expect(part).not_to include('tab=digest_rules') }
    end
  end

  # ------------------------------------------------------------------
  # Start date column (always shown, whatever the rule's options)
  # ------------------------------------------------------------------
  describe 'start date column' do
    let!(:started)  { make_issue(subject: 'Has a start', start_date: 3.days.from_now.to_date, due_date: 9.days.from_now.to_date) }
    let!(:no_start) { make_issue(subject: 'No start') }
    let(:header)    { I18n.t('redmine_mail_digest.mailer.column_start_date') }

    it 'is shown for a rule without the starting-soon option' do
      expect(rule.include_starting_soon).to be(false)
      html = described_class.digest_email(rule, user, [started, no_start], nil).html_part.body.to_s
      expect(html).to include("<th>#{header}</th>")
    end

    it 'renders the start date before the due date in the HTML row, and a dash when there is none' do
      html = described_class.digest_email(rule, user, [started, no_start], nil).html_part.body.to_s
      expect(html).to match(%r{<td>#{Regexp.escape(I18n.l(started.start_date))}</td>\s*<td class="[^"]*">#{Regexp.escape(I18n.l(started.due_date))}</td>})
      expect(html.index("<th>#{header}</th>")).to be < html.index("<th>#{I18n.t('redmine_mail_digest.mailer.column_due_date')}</th>")
      expect(html).to match(%r{<td>—</td>\s*<td class="[^"]*">—</td>})
    end

    it 'is shown in the grouped layout too' do
      html = described_class.digest_email(rule, user, [started], { 'Group' => [started] }).html_part.body.to_s
      expect(html).to include("<th>#{header}</th>")
      expect(html).to include(I18n.l(started.start_date))
    end

    it 'adds a Start line to the text part, formatted like the due date' do
      text = described_class.digest_email(rule, user, [started, no_start], nil).text_part.body.to_s
      expect(text).to include("Start date: #{I18n.l(started.start_date)}  Due date: #{I18n.l(started.due_date)}")
      expect(text).to include('Start date: —  Due date: —')
    end
  end

  # ------------------------------------------------------------------
  # Text body
  # ------------------------------------------------------------------
  describe 'text body' do
    let!(:issue) { make_issue(subject: 'A text-mode issue') }
    let(:mail)   { described_class.digest_email(rule, user, [issue], nil) }
    let(:text)   { mail.text_part.body.to_s }

    it 'includes the issue id, subject and URL' do
      expect(text).to include("##{issue.id}")
      expect(text).to include('A text-mode issue')
      expect(text).to include("https://redmine.example.com/issues/#{issue.id}")
    end

    it 'includes the project and rule name header' do
      expect(text).to include('My Project')
      expect(text).to include('Daily open issues')
    end

    it 'includes the footer notice' do
      expect(text).to include('You received this digest because you are a member of My Project.')
    end
  end

  # ------------------------------------------------------------------
  # redmine_view_issue_description, when installed, refuses the issue page to some users
  # ------------------------------------------------------------------
  describe 'issues the recipient may not open' do
    let!(:closed) { make_issue(subject: 'Refused & <b> "q"') }
    let!(:opened) { make_issue(subject: 'Opened issue') }

    before do
      recipient = user
      closed.define_singleton_method(:detail_access_granted?) { |viewer| viewer != recipient }
      opened.define_singleton_method(:detail_access_granted?) { |viewer| viewer == recipient }
    end

    [nil, 'Group'].each do |group|
      it "shows them without a link#{' in a grouped digest' if group}" do
        issues = [closed, opened]
        mail = described_class.digest_email(rule, user, issues, group && { group => issues })
        html = Nokogiri::HTML5(mail.html_part.body.decoded)
        text = mail.text_part.body.decoded

        expect(html.css('tbody a').map { |a| [a['href'], a.text] }).to eq(
          ["##{opened.id}", 'Opened issue'].map { |title| ["https://redmine.example.com/issues/#{opened.id}", title] }
        )
        expect(html.css('tbody tr').first.css('td').map(&:text)).to include("##{closed.id}", 'Refused & <b> "q"')
        expect(text).to include("##{closed.id}  [", 'Refused & ', "https://redmine.example.com/issues/#{opened.id}\n")
        expect(text).not_to include("/issues/#{closed.id}\n")
      end
    end
  end

  # ------------------------------------------------------------------
  # Empty digest (send_empty=true)
  # ------------------------------------------------------------------
  describe 'empty digest with send_empty=true' do
    let(:mail) { described_class.digest_email(rule, user, [], nil) }

    it 'renders the "No issues matched" message in HTML' do
      expect(mail.html_part.body.to_s).to include('No issues matched this digest.')
    end

    it 'renders the "No issues matched" message in text' do
      expect(mail.text_part.body.to_s).to include('No issues matched this digest.')
    end

    it 'still produces a deliverable multipart email' do
      expect(mail).to be_multipart
      expect { mail.deliver_now }.not_to raise_error
    end
  end

  # ------------------------------------------------------------------
  # Grouped layout
  # ------------------------------------------------------------------
  describe 'grouped layout' do
    let!(:carol) do
      u = create(:user, firstname: 'Carol', lastname: 'Developer')
      add_member(u)
      u
    end
    let!(:dave) do
      u = create(:user, firstname: 'Dave', lastname: 'Viewer')
      add_member(u)
      u
    end
    let!(:i1) { make_issue(subject: 'Login bug', assigned_to: carol) }
    let!(:i2) { make_issue(subject: 'CSV export', assigned_to: carol) }
    let!(:i3) { make_issue(subject: 'Report fails', assigned_to: dave) }
    let(:grouped) do
      {
        'Assignee: Carol Developer' => [i1, i2],
        'Assignee: Dave Viewer'     => [i3]
      }
    end
    let(:mail) { described_class.digest_email(rule, user, [i1, i2, i3], grouped) }

    it 'renders an <h3> header per group in HTML' do
      html = mail.html_part.body.to_s
      expect(html).to include('<h3>')
      expect(html).to include('Assignee: Carol Developer')
      expect(html).to include('Assignee: Dave Viewer')
    end

    it 'renders --- group markers in text' do
      text = mail.text_part.body.to_s
      expect(text).to include('--- Assignee: Carol Developer (2) ---')
      expect(text).to include('--- Assignee: Dave Viewer (1) ---')
    end
  end

  # ------------------------------------------------------------------
  # Overdue marker
  # ------------------------------------------------------------------
  describe 'overdue marker' do
    let!(:overdue) { make_issue(subject: 'Late item', due_date: 3.days.ago.to_date) }
    let!(:future)  { make_issue(subject: 'On time',   due_date: 3.days.from_now.to_date) }
    let(:mail) { described_class.digest_email(rule, user, [overdue, future], nil) }
    let(:html) { mail.html_part.body.to_s }

    it 'adds the overdue CSS class to a past-due date cell' do
      expect(html).to match(/class="overdue"[^>]*>#{Regexp.escape(I18n.l(overdue.due_date))}/)
    end

    it 'does not add the overdue CSS class to a future-due date cell' do
      future_str = I18n.l(future.due_date)
      expect(html).not_to match(/class="overdue"[^>]*>#{Regexp.escape(future_str)}/)
    end
  end

  # ------------------------------------------------------------------
  # Intro text
  # ------------------------------------------------------------------
  describe 'optional intro' do
    let!(:issue) { make_issue }
    let(:intro) { 'Good morning! Here is your daily summary of open issues.' }

    it 'renders the intro text in both parts when set' do
      rule.update!(email_intro: intro)
      mail = described_class.digest_email(rule, user, [issue], nil)
      expect(mail.html_part.body.to_s).to include('Good morning!')
      expect(mail.text_part.body.to_s).to include('Good morning!')
    end

    it 'omits the intro block when blank' do
      rule.update!(email_intro: nil)
      mail = described_class.digest_email(rule, user, [issue], nil)
      # The CSS rule .email-intro is always present in the <style> block; check
      # specifically that the wrapping <div class="email-intro"> is not emitted.
      expect(mail.html_part.body.to_s).not_to include('<div class="email-intro">')
    end
  end

  # ------------------------------------------------------------------
  # Intro is rendered with Redmine text formatting (regression)
  #
  # Previously the HTML part used simple_format, so wiki markup entered via the
  # form's toolbar/preview appeared literally in the delivered email — the
  # preview lied. The HTML part must now run the intro through `textilizable`,
  # consistent with the rule's show page and the form preview pane.
  # ------------------------------------------------------------------
  describe 'intro formatting' do
    let!(:issue) { make_issue }

    before do
      # Pin the formatter to textile so the assertion is deterministic across
      # Redmine 5.1 / 6.1 (both ship textile; common_mark only exists on 6.x).
      allow(Setting).to receive(:text_formatting).and_return('textile')
    end

    it 'renders the intro through Redmine formatting in the HTML part' do
      rule.update!(email_intro: 'Hello *world*')
      mail = described_class.digest_email(rule, user, [issue], nil)
      html = mail.html_part.body.to_s
      expect(html).to include('<strong>world</strong>')   # formatted, not literal
      expect(html).not_to include('Hello *world*')         # raw markup not leaked
    end

    it 'does not raise when the intro references an issue (route helper resolves)' do
      rule.update!(email_intro: "See ##{issue.id} for details")
      expect {
        described_class.digest_email(rule, user, [issue], nil).deliver_now
      }.not_to raise_error
    end
  end
end

RSpec.describe IssueDigestMailer, type: :mailer do
  describe 'digest base URL' do
    it 'uses parsed host, port, and script_name from Redmine settings' do
      allow(Setting).to receive(:respond_to?).and_call_original
      allow(Setting).to receive(:respond_to?).with(:protocol).and_return(true)
      allow(Setting).to receive(:respond_to?).with(:host_name).and_return(true)
      allow(Setting).to receive(:protocol).and_return('https')
      allow(Setting).to receive(:host_name).and_return('redmine.example.com:8443/redmine')

      helper = Class.new do
        include IssueDigestMailer::DigestHelper
      end.new

      expect(helper.base_url).to eq('https://redmine.example.com:8443/redmine')
    end
  end
end
