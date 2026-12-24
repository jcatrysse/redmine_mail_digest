# frozen_string_literal: true

module IssueDigest
  # Opens Project > Settings, where the Digest Rules tab is, for users with a
  # digest permission in that project.
  #
  # Mapping projects#settings in the permissions themselves, as core does for
  # manage_categories, opens an empty settings page once the module is off:
  # Redmine checks the module per action there, and edit_project always maps
  # this one. Asking for the permission by name includes its module and, in a
  # closed project, whether it is a read permission.
  module UserPatch
    DIGEST_PERMISSIONS = %i[view_digest_rules manage_digest_rules].freeze

    def allowed_to?(action, context, options = {}, &block)
      super || (context.is_a?(Project) && project_settings_action?(action) &&
                digest_rules_allowed?(context, &block))
    end

    # Whether the user has either digest permission in the project.
    def digest_rules_allowed?(project, &block)
      DIGEST_PERMISSIONS.any? { |permission| allowed_to?(permission, project, &block) }
    end

    private

    def project_settings_action?(action)
      action.is_a?(Hash) && action[:controller] == 'projects' && action[:action] == 'settings'
    end
  end
end
