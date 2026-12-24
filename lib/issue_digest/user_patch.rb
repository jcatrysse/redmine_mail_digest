# frozen_string_literal: true

module IssueDigest
  # Opens Project > Settings, where the Digest Rules tab is, for users with a
  # digest permission in that project.
  #
  # Mapping projects#settings in the permissions themselves, as core does for
  # manage_categories, opens an empty settings page once the module is off:
  # Redmine checks the module per action there, and edit_project always maps
  # this one. The rule list is mapped by the digest permissions only, so asking
  # for that action includes the module.
  module UserPatch
    def allowed_to?(action, context, options = {}, &block)
      super || (context.is_a?(Project) && project_settings_action?(action) &&
                digest_rules_allowed?(context, options, &block))
    end

    # Whether the user may see the digest rules of the project: with either
    # digest permission.
    def digest_rules_allowed?(project, options = {}, &block)
      allowed_to?({ controller: 'issue_digest_rules', action: 'index' }, project, options, &block)
    end

    private

    def project_settings_action?(action)
      action.is_a?(Hash) && action[:controller] == 'projects' && action[:action] == 'settings'
    end
  end
end
