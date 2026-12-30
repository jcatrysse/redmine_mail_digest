# Changelog
## [Unreleased]
### Changed (Redmine 7 migration)
- Requires Redmine 6.0 or later (was 5.1); GEOxyz runs it on Redmine 7.0.
  The Redmine 5.1 code paths added during the migration are gone, and so is
  the Redmine 5.1 CI workflow.
- Digest mails carry `Auto-Submitted: auto-generated` and
  `X-Auto-Response-Suppress: All`, like Redmine's own notifications, so
  out-of-office and vacation responders do not answer them.
- Action links and buttons (new, edit, run history, preview, enable, disable,
  delete) draw their icon with Redmine's SVG sprites on Redmine 6 and 7, where
  the `icon-*` background images are gone. Redmine 5.1 keeps the CSS icons.

- *View digest rules* and *manage digest rules* now open the project settings
  (only the tabs the role allows), as core does for *manage categories*:
  view-only users had no way to the rules, and every save redirects to the
  Digest Rules tab, which was a 403 for a role without another settings
  permission. The rules live in that tab only: `/projects/<id>/digest_rules`
  redirects to it, and the rule pages mark *Settings* in the project menu.
- The digest permissions open the project settings only while the *Issue
  Digests* module is on in that project; in a closed project they still open
  them, with the rules read-only.
- *Manage digest rules* includes viewing the rules and their run history; before,
  a role without *view digest rules* could change a rule but not see the list.
- Digest mails are in the recipient's language, or in Redmine's default language
  for a user without one, like Redmine's own mails; they were always in English.
  The labels in the plain-text part are now those of the HTML part.
- Digests of closed projects are no longer sent, nor in a forced or manual run,
  like those of archived projects. They resume when the project is reopened.
- The "Manage digest settings" link in the footer of a digest mail is only there
  for recipients with *view digest rules* or *manage digest rules* in the project.
- Switching the **e-mail address lookup** off now also stops mail to the
  addresses already stored on rules (before, it only hid the form field). The
  rule pages mark such addresses "not sent".
- The Digest Rules settings tab is added through `ProjectsController`'s helper
  chain instead of an `alias_method` chain on `ProjectsHelper`: with another
  plugin that prepends onto `ProjectsHelper#project_settings_tabs` and loads
  first, Project > Settings answered HTTP 500.

### Fixed
- A digest shows each recipient the fields of the issue page, also in its groups
  and order: a field switched off for the tracker, or hidden from the recipient
  by redmine_issue_field_visibility, is left out.
- Rule form: the send time shows hours and minutes only; Firefox also showed
  seconds and milliseconds.
- Rule form: the timezone select shows the timezone the rule has. For a rule
  stored with `UTC`, or with a zone Rails does not list, it showed the first
  option, (UTC-12:00) International Date Line West, and saving kept that.
- With redmine_view_issue_description, an issue whose page the recipient may not
  open is in the digest without a link: it led to a 403.
- Digest Rules list: "No runs recorded yet" was unreadable (a block-level
  notice inside a table cell), and rule names are left-aligned as in Redmine's
  own lists. The browser title of the rule pages names the page.
- Digest Rules list and run history: a table wider than the page scrolls;
  before, its last columns and buttons were cut off, on a phone and in longer
  languages.
- Weekdays in the schedule and in the rule form follow the user's language;
  they were English in every language.
- New rule form: with Redmine's default time zone unset, the timezone select
  preselected "(UTC-12:00) International Date Line West" instead of UTC (the
  default `UTC` matched no option; the select lists `Etc/UTC`). Saving the
  form unchanged scheduled the digest 12 hours late.
- Plugin settings: the hidden field of the e-mail address lookup switch carried
  the checkbox's id, so the id was duplicated and clicking the label did not
  toggle the checkbox.
- Redmine 6 and 7: form labels and validation messages showed humanized
  attribute names ("Grace window hours", "End on") in every language instead
  of the plugin's translations. Redmine 6 moved the `field_*` lookup from
  `ActiveRecord::Base` to `ApplicationRecord`; the models now inherit from it
  where it exists.
- Validation errors for the schedule (time window, days, day of month,
  interval) and for an end date before the start date read "Translation
  missing" in every language. Added the messages to all shipped locales.
- Rule form: the schedule blocks share field names (`schedule_config[day]`
  for weekly and monthly, `[every]` for every N days/weeks/hours/minutes), and
  the hidden blocks were submitted too, so the last block won: a weekly rule
  on Wednesday was saved as Monday, "every 3 days" as every 1 day. Fields of
  hidden blocks are now disabled, and switching to a type without settings
  clears the old ones.

### Added
- **Open issues starting soon**: new "Include" option with its own day count
  (1-365, default 7). Adds open issues whose start date is between today and
  today + N days, OR-combined with the other "Include" options, same date rules
  as "Open issues due soon".
- **Only unassigned issues**: new narrowing option, AND-combined, keeps only
  issues with no assignee (an issue assigned to a group is not unassigned, as
  in Redmine's "Assignee: none" filter). Refused together with the "Assigned
  users" recipient mode or "Only assigned to recipient" (always empty).
  Typical use: recipient "specific user" + "starting soon" + "only unassigned".
- The digest mail (HTML and text) shows the **start date** of every issue, for
  every rule, next to the due date.
- Migration 011 adds `include_starting_soon`, `starting_soon_days` and
  `filter_unassigned` with defaults that keep existing rules unchanged; run
  `rake redmine:plugins:migrate` after upgrading. The migration is reversible.
- **In-UI dry-run preview** — the digest rule page now has a "Preview (dry run)"
  button that runs the real send path in dry-run mode (no emails, no records
  written) and shows, per recipient, what *would* happen (would send N issues /
  would skip / would fail). Only issue counts are shown — never issue titles —
  so the preview can never reveal issues a user could not otherwise see. Gated
  by the *manage digest rules* permission.

### Changed (issue filtering)
- The single **"New or updated since last run"** option is split into two
  independent, cumulative checkboxes: **"Newly created since last run"** and
  **"Updated since last run"**. A rule can now narrow on creation, on update, or
  on both. Migration 009 backfills both flags to true for rules that had the old
  option enabled, so existing behaviour is preserved; run
  `rake redmine:plugins:migrate` after upgrading. The migration is reversible.
- The recipient form shows a small info icon next to the
  Assignees/Authors/Watchers modes explaining that recipients are derived from
  the matching issues and each recipient only sees their own relevant issues
  (unless also selected via a broad mode).

### Fixed (database portability)
- The plugin could not be installed on **MySQL**: the migrations created the
  foreign keys to Redmine's core tables (`projects`, `users`) as `bigint`, but
  Redmine's legacy primary keys are `int(11)`. MySQL rejects the type mismatch
  (errno 150); PostgreSQL tolerated it. Those four FK columns are now pinned to
  `:integer`. Plugin-internal foreign keys (which reference the plugin's own
  `bigint`-keyed tables) are unchanged. Added a MySQL CI workflow.
- Added migration 008 to converge installs created before the fix: it converts
  any still-`bigint` core foreign-key columns (`project_id`, `created_by_id`,
  `updated_by_id`, `user_id`) to `:integer`, matching a fresh install. It is a
  safe no-op where the columns are already integer, preserves existing foreign
  keys and indexes, and is data-safe (Redmine ids fit in a 32-bit integer).
  Run `rake redmine:plugins:migrate` after upgrading to apply it.

### Changed
- The "Include …" issue filters are now consistently **additive (OR)**: checking
  "Recently updated"/"Recently created" alongside a status filter now ADDS those
  issues instead of narrowing the result, matching the on-screen hint. Narrowing
  controls (New/updated since last run, saved query, personalization) still apply
  with AND on top.
- The Filters form is grouped into "Include issues matching any of these" and
  "Then narrow the matched issues" for clarity; sub-project scope moved next to
  the saved-query selector.
- "New since last run only" renamed to **"New or updated since last run"** with
  matching help text, since the filter already matched updated (not only created)
  issues. Behavior unchanged; copy now reflects it across all locales.
- Recipient form now states that recipient modes are combined (union) and adds a
  "Personalization" sub-group explaining that those filters narrow each
  recipient's list (and that the Assignees/Authors/Watchers modes self-narrow).
- The "When trigger falls on weekend" dropdown is disabled unless "Weekdays only"
  is enabled, and "Send even if no issues match" warns about the empty-digest
  fan-out when combined with a broad recipient mode and a personalization filter.

### Fixed
- Recipient resolution for the `assignees`/`authors`/`watchers` modes now runs
  against the rule's *filtered* matching issues instead of every issue in the
  project. Previously a rule such as "open issues, new since last run" resolved
  every historical assignee in the project as a recipient (regardless of the
  status/date/`only_since_last_run` filters), which could email the whole team.
- When a recipient is selected *because* they are an assignee/author/watcher of
  matching issues, their digest is now scoped to the issues backing that
  relationship (source-aware personalization). Recipients added via a broad mode
  (project members, role, specific user, email) still receive the full matching
  list. A recipient who qualifies via both keeps the broad (full-list) behavior.

## [1.0.0] — initial release

