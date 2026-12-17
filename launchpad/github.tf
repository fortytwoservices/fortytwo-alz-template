# This repo (the platform repo), which a person creates and copies from Fortytwo's. Launchpad sets it up and keeps it
# as set. The GitHub provider signs in as the customer's deploy App (GITHUB_TOKEN from the workflow).

data "github_team" "reviewer" {
  for_each = local.team ? toset([]) : local.reviewer_teams
  slug     = each.key
}

data "github_user" "reviewer" {
  for_each = local.team ? toset([]) : local.reviewer_users
  username = each.key
}

# One environment per root and kind. <root>-plan: any branch, no review. <root>-apply: main only, and on Enterprise a
# reviewer approves each run. launchpad-plan and launchpad-apply were made by launchpad/prepare.sh and are imported
# (imports.tf).
resource "github_repository_environment" "this" {
  for_each = local.environments

  repository  = local.repository
  environment = each.key

  dynamic "reviewers" {
    for_each = each.value.kind == "apply" && !local.team ? [true] : []
    content {
      teams = [for team in data.github_team.reviewer : tonumber(team.id)]
      users = [for user in data.github_user.reviewer : tonumber(user.id)]
    }
  }

  dynamic "deployment_branch_policy" {
    for_each = each.value.kind == "apply" ? [true] : []
    content {
      protected_branches     = false
      custom_branch_policies = true
    }
  }

  depends_on = [terraform_data.customer]
}

# main only. launchpad-apply's rule was made by launchpad/prepare.sh with its environment, and stays as it is.
resource "github_repository_environment_deployment_policy" "main" {
  for_each = { for key, environment in local.environments : key => environment if environment.kind == "apply" && environment.root != "launchpad" }

  repository     = local.repository
  environment    = github_repository_environment.this[each.key].environment
  branch_pattern = "main"
}

# IDs and names only, no secrets.
resource "github_actions_environment_variable" "this" {
  for_each = merge(local.environment_variables, local.plan_variables)

  repository    = local.repository
  environment   = github_repository_environment.this[each.value.environment].environment
  variable_name = each.value.name
  value         = each.value.value
}

# The key that encrypts the plan handed from plan to apply: one per root, the same on its two environments.
# launchpad's own was set by launchpad/prepare.sh.
resource "random_password" "tfplan" {
  for_each = toset(["platform", "vending"])

  length  = 48
  special = false
}

resource "github_actions_environment_secret" "tfplan" {
  for_each = { for key, environment in local.environments : key => environment if environment.root != "launchpad" }

  repository      = local.repository
  environment     = github_repository_environment.this[each.key].environment
  secret_name     = "TFPLAN_PASSPHRASE"
  plaintext_value = random_password.tfplan[each.value.root].result
}

# main changes only through a pull request, and is never rewritten or deleted. The job "Fortytwo files unchanged", in
# the "Fortytwo synced files integrity check" workflow, must pass.
# The plans aren't required checks: each runs only when its paths change.
# The admins' bypass, from customer.yaml. A change to it makes the ruleset again (below).
resource "terraform_data" "admins_bypass" {
  input = local.admins_bypass
}

resource "github_repository_ruleset" "main" {
  name        = "main"
  repository  = local.repository
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  # Repository admins may merge without the approvals, when customer.yaml allows it (github.admins_bypass).
  dynamic "bypass_actors" {
    for_each = local.admins_bypass ? [true] : []
    content {
      actor_id    = 5 # the repository admin role
      actor_type  = "RepositoryRole"
      bypass_mode = "pull_request"
    }
  }

  rules {
    deletion         = true
    non_fast_forward = true

    pull_request {
      required_approving_review_count   = local.required_approvals
      dismiss_stale_reviews_on_push     = true
      require_code_owner_review         = false
      require_last_push_approval        = false
      required_review_thread_resolution = false
    }

    required_status_checks {
      strict_required_status_checks_policy = false
      required_check {
        context = "Fortytwo files unchanged"
      }
    }
  }

  # GitHub leaves bypass_actors out of a ruleset it returns to a token that can't administer it, such as the plan's
  # read-only one, and the provider reads that as none (integrations/terraform-provider-github#3687). Every plan then
  # added the bypass again. So the plan doesn't compare it, and a change to github.admins_bypass makes the ruleset again
  # instead: main is unprotected for the seconds between the two.
  lifecycle {
    ignore_changes       = [bypass_actors]
    replace_triggered_by = [terraform_data.admins_bypass]
  }
}

# Landing zone repos call this repo's _tf-plan.yml and _tf-apply.yml. A public repo's workflows are open to all already.
resource "github_actions_repository_access_level" "this" {
  count = data.github_repository.this.visibility == "public" ? 0 : 1

  repository   = local.repository
  access_level = "organization"
}

# The runner labels every workflow here runs on, as JSON: the workflows read it, and fall back to GitHub's hosted
# runners while it isn't set (launchpad's first run).
resource "github_actions_variable" "runs_on" {
  repository    = local.repository
  variable_name = "RUNS_ON"
  value         = jsonencode(local.runner_labels)
}

# How an apply is approved (_tf-apply.yml). environment: by the apply environment's reviewers (GitHub Enterprise).
# rerun: each apply stops before it starts, and someone with write access re-runs the run's failed jobs (GitHub Team,
# where a private repo's environment can't have reviewers). While it isn't set, applies stop that way too.
resource "github_actions_variable" "apply_approval" {
  repository    = local.repository
  variable_name = "APPLY_APPROVAL"
  value         = local.team ? "rerun" : "environment"
}

# false: the sync leaves templates/ alone, and the integrity check doesn't check it.
resource "github_actions_variable" "sync_templates" {
  repository    = local.repository
  variable_name = "FORTYTWO_SYNC_TEMPLATES"
  value         = tostring(local.sync_templates)
}

# Set last: platform.yml and vending.yml wait for it, so they never run before their environments, identities, state
# and rights exist.
resource "github_actions_variable" "ready" {
  repository    = local.repository
  variable_name = "LAUNCHPAD_READY"
  value         = "true"

  depends_on = [
    github_actions_environment_variable.this,
    github_actions_environment_secret.tfplan,
    github_repository_environment_deployment_policy.main,
    azapi_resource.credential,
    azapi_resource.role_assignment,
  ]
}
