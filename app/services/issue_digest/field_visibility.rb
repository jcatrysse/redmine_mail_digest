# frozen_string_literal: true

module IssueDigest
  # The issue fields a recipient does not see on the issue page: those switched
  # off for the tracker, and those redmine_issue_field_visibility, when
  # installed, hides from the recipient in the project of the issue.
  module FieldVisibility
    module_function

    def hidden?(issue, field, user)
      return issue.disabled_core_fields.include?(field) unless issue.respond_to?(:with_hidden_core_fields_for_user)

      issue.with_hidden_core_fields_for_user(user) { issue.disabled_core_fields.include?(field) }
    end
  end
end
