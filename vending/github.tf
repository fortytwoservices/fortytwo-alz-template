# Each workload's repo, through the customer's deploy App (docs/configuration.md, design.md section 5):
# - the repo, [<prefix>-]<workload>-<suffix>: internal on GitHub Enterprise, private on Team; archived, never deleted,
#   when its workload's last landing zone file goes;
# - its people, from <workload>-github-users.yaml, as collaborators: owners maintain, contributors write. Not teams:
#   those would need the App to write the organization's members, which reaches every team and so every repo;
# - main by pull request only: one approval from someone other than the author and the last pusher. Maintainers may
#   merge without it; the App may write, for the workflow files below;
# - its OIDC subject: repo, context (the environment) and job_workflow_ref, which the identities' federated
#   credentials match (identities.tf). RUNS_ON, as the platform repo's;
# - the starter from templates/landingzone/, written once and the team's afterwards; and the workflows, vending's,
#   written again when the template changes;
# - each landing zone's environments, <workload>-<env>-plan and -apply (main only, with reviewers on Enterprise),
#   with its variables (LANDINGZONE among them) and TFPLAN_PASSPHRASE. A decommissioned landing zone loses them.

variable "github_app_slug" {
  description = "The deploy App's slug. The pipeline passes it (TF_VAR_github_app_slug): the App may write past each repo's ruleset."
  type        = string
  default     = ""
}

data "github_app" "deploy" {
  count = var.github_app_slug != "" ? 1 : 0

  slug = var.github_app_slug
}

locals {
  enterprise = try(tostring(local.customer.github.plan), "enterprise") != "team"
  template   = "${path.root}/../templates/landingzone"

  # Each workload's repo, and its environments being kept, in promotion order.
  repositories = {
    for workload, environments in local.workloads : workload => {
      name         = local.landingzones["${workload}-${environments[0]}"].repository
      environments = [for environment in environments : environment if !local.landingzones["${workload}-${environment}"].decommission]
    }
  }

  collaborators = merge([
    for workload, users in local.github_users : merge(
      { for login in users.contributors : "${workload}/${login}" => { workload = workload, login = login, permission = "push" } },
      { for login in users.owners : "${workload}/${login}" => { workload = workload, login = login, permission = "maintain" } },
    ) if contains(keys(local.repositories), workload)
  ]...)

  # The starter: once per repo, and a tfvars folder once per environment.
  starter_files = merge(
    {
      for pair in setproduct(keys(local.repositories), sort(setunion(["README.md", ".gitignore"], fileset(local.template, "terraform/*.tf")))) :
      "${pair[0]}/${pair[1]}" => { workload = pair[0], path = pair[1], content = file("${local.template}/${pair[1]}") }
    },
    {
      for key, lz in local.landingzones : "${lz.workload}/terraform/tfvars/${lz.environment}/README.md" => {
        workload = lz.workload
        path     = "terraform/tfvars/${lz.environment}/README.md"
        content  = file("${local.template}/terraform/tfvars/_environment/README.md")
      }
    },
  )

  # The workflows: one per environment being kept, and one for all of them.
  workflow_files = merge(
    {
      for key, lz in local.landingzones : "${lz.workload}/.github/workflows/${lz.environment}.yml" => {
        workload = lz.workload
        path     = ".github/workflows/${lz.environment}.yml"
        content = replace(replace(replace(file("${local.template}/.github/workflows/environment.yml"),
          "__PLATFORM_REPOSITORY__", local.platform_repo_fullname),
          "__WORKLOAD__", lz.workload),
        "__ENVIRONMENT__", lz.environment)
      } if !lz.decommission
    },
    {
      for workload, repository in local.repositories : "${workload}/.github/workflows/all-environments.yml" => {
        workload = workload
        path     = ".github/workflows/all-environments.yml"
        content = replace(replace(replace(file("${local.template}/.github/workflows/all-environments.yml"),
          "__WORKLOAD__", workload),
          "__ORDER__", join(", ", repository.environments)),
          "__JOBS__", join("\n", [
            for index, environment in repository.environments : trimsuffix(replace(replace(file("${local.template}/.github/workflows/all-environments-job.yml"),
              "__NEEDS__", index == 0 ? "" : "    needs: ${repository.environments[index - 1]}\n"),
            "__ENVIRONMENT__", environment), "\n")
        ]))
      } if length(repository.environments) > 0
    },
  )

  # Each landing zone being kept, plan and apply.
  environments = merge([
    for key, lz in local.landingzones : {
      for kind in ["plan", "apply"] : "${key}-${kind}" => { landingzone = key, workload = lz.workload, kind = kind }
    } if !lz.decommission
  ]...)

  # Who approves applies: the file's github.reviewers, else the repo's owners.
  reviewers = {
    for key, lz in local.landingzones : key => (
      length(lz.reviewers.teams) + length(lz.reviewers.users) > 0 ? lz.reviewers :
      { teams = [], users = try(local.github_users[lz.workload].owners, []) }
    )
  }
  reviewer_logins = toset(flatten([for key, reviewers in local.reviewers : reviewers.users if !local.landingzones[key].decommission]))
  reviewer_teams  = toset(flatten([for key, reviewers in local.reviewers : reviewers.teams if !local.landingzones[key].decommission]))

  # What vending made for each landing zone, for its repo: var.landingzone (templates/landingzone/terraform/variables.tf).
  landingzone_variable = {
    for key, lz in local.landingzones : key => jsonencode({
      workload        = lz.workload
      environment     = lz.environment
      subscription_id = lz.subscription_id
      region          = lz.region
      naming = {
        suffix          = lz.suffix
        suffix_region   = lz.suffix_region
        region_in_names = local.region_in_names
      }
      network = local.has_network[key] ? local.network_names[key] : null
      groups  = { for role in keys(lz.rbac_entra_groups) : role => azuread_group.landingzone["${key}/${role}"].object_id }
      tags    = local.tags[key]
    }) if !lz.decommission
  }

  environment_variables = merge([
    for name, environment in local.environments : {
      for variable, value in merge({
        AZURE_TENANT_ID         = tostring(local.customer.tenant_id)
        AZURE_SUBSCRIPTION_ID   = local.landingzones[environment.landingzone].subscription_id
        AZURE_CLIENT_ID         = azapi_resource.identity["${environment.landingzone}/${environment.kind}"].output.properties.clientId
        TFSTATE_SUBSCRIPTION_ID = lower(tostring(local.customer.subscriptions.management))
        TFSTATE_RESOURCE_GROUP  = local.state_resource_group
        TFSTATE_STORAGE_ACCOUNT = local.landingzones[environment.landingzone].storage_account
        TFSTATE_CONTAINER       = local.state_container
        TFSTATE_KEY             = local.state_key
        LANDINGZONE             = local.landingzone_variable[environment.landingzone]
        }, environment.kind == "plan" ? {
        APPLY_ON_PUSH = tostring(local.landingzones[environment.landingzone].apply_on_push)
      } : {}) : "${name}/${variable}" => { environment = name, workload = environment.workload, name = variable, value = value }
    }
  ]...)
}

resource "github_repository" "landingzone" {
  for_each = local.repositories

  name                   = each.value.name
  description            = "${each.key}: the Terraform of its landing zones. Made by Fortytwo ALZ vending, from ${local.platform_repository}."
  visibility             = local.enterprise ? "internal" : "private"
  auto_init              = true
  has_issues             = true
  has_projects           = false
  has_wiki               = false
  delete_branch_on_merge = true
  archive_on_destroy     = true

  # GitHub leaves a repo's merge settings out of what it returns to a token that can't administer the repo, such as
  # the plan's read-only one, and the provider reads them as off. Every plan then set them again. So they are set when
  # the repo is made, and plans don't compare them: a change to them here doesn't reach a repo that exists already.
  lifecycle {
    ignore_changes = [
      allow_merge_commit,
      allow_rebase_merge,
      allow_squash_merge,
      delete_branch_on_merge,
      merge_commit_message,
      merge_commit_title,
      squash_merge_commit_message,
      squash_merge_commit_title,
    ]
  }

  depends_on = [terraform_data.landingzone_checks]
}

resource "github_repository_collaborator" "landingzone" {
  for_each = local.collaborators

  repository = github_repository.landingzone[each.value.workload].name
  username   = each.value.login
  permission = each.value.permission
}

# Who may bypass the landing zone repos' rulesets (below): the maintain role, and the deploy App if it is known. A
# change to it makes the rulesets again.
resource "terraform_data" "landingzone_bypass" {
  input = concat(["RepositoryRole/2/pull_request"], [for app in data.github_app.deploy : "Integration/${app.id}/always"])
}

resource "github_repository_ruleset" "landingzone" {
  for_each = local.repositories

  name        = "main"
  repository  = github_repository.landingzone[each.key].name
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  # Maintainers (owners) may merge without the review, through a pull request.
  bypass_actors {
    actor_id    = 2 # the maintain role
    actor_type  = "RepositoryRole"
    bypass_mode = "pull_request"
  }

  # The deploy App writes the workflow files.
  dynamic "bypass_actors" {
    for_each = data.github_app.deploy
    content {
      actor_id    = tonumber(bypass_actors.value.id)
      actor_type  = "Integration"
      bypass_mode = "always"
    }
  }

  rules {
    deletion         = true
    non_fast_forward = true

    pull_request {
      required_approving_review_count = 1
      require_last_push_approval      = true
    }
  }

  # GitHub leaves bypass_actors out of a ruleset it returns to a token that can't administer it, such as the plan's
  # read-only one, and the provider reads that as none (integrations/terraform-provider-github#3687). Every plan then
  # added the bypass again. So the plan doesn't compare it, and a change to who may bypass makes the rulesets again
  # (terraform_data.landingzone_bypass): main is unprotected for the seconds between the two.
  lifecycle {
    ignore_changes       = [bypass_actors]
    replace_triggered_by = [terraform_data.landingzone_bypass]
  }
}

resource "github_actions_repository_oidc_subject_claim_customization_template" "landingzone" {
  for_each = local.repositories

  repository         = github_repository.landingzone[each.key].name
  use_default        = false
  include_claim_keys = ["repo", "context", "job_workflow_ref"]
}

resource "github_actions_variable" "runs_on" {
  for_each = local.repositories

  repository    = github_repository.landingzone[each.key].name
  variable_name = "RUNS_ON"
  value         = jsonencode(try(local.customer.github.runner_labels, ["ubuntu-latest"]))
}

# How an apply is approved (the platform repo's _tf-apply.yml): environment, by the apply environment's reviewers
# (Enterprise); rerun, by re-running the run's failed jobs, as a private repo's environment can't have reviewers on Team.
resource "github_actions_variable" "apply_approval" {
  for_each = local.repositories

  repository    = github_repository.landingzone[each.key].name
  variable_name = "APPLY_APPROVAL"
  value         = local.enterprise ? "environment" : "rerun"
}

resource "github_repository_file" "starter" {
  for_each = local.starter_files

  repository          = github_repository.landingzone[each.value.workload].name
  branch              = "main"
  file                = each.value.path
  content             = each.value.content
  commit_message      = "Starter from ${local.platform_repository}'s templates/landingzone (Fortytwo ALZ vending)"
  overwrite_on_create = true

  # The team's from now on.
  lifecycle {
    ignore_changes = [content, commit_message]
  }

  depends_on = [github_repository_ruleset.landingzone]
}

resource "github_repository_file" "workflow" {
  for_each = local.workflow_files

  repository          = github_repository.landingzone[each.value.workload].name
  branch              = "main"
  file                = each.value.path
  content             = each.value.content
  commit_message      = "Workflow from ${local.platform_repository}'s templates/landingzone (Fortytwo ALZ vending)"
  overwrite_on_create = true

  depends_on = [github_repository_ruleset.landingzone, github_repository_file.starter]
}

data "github_user" "reviewer" {
  for_each = local.enterprise ? local.reviewer_logins : toset([])

  username = each.key
}

data "github_team" "reviewer" {
  for_each = local.enterprise ? local.reviewer_teams : toset([])

  slug = each.key
}

resource "github_repository_environment" "landingzone" {
  for_each = local.environments

  repository  = github_repository.landingzone[each.value.workload].name
  environment = each.key

  dynamic "reviewers" {
    for_each = each.value.kind == "apply" && local.enterprise ? [local.reviewers[each.value.landingzone]] : []
    content {
      teams = [for slug in reviewers.value.teams : tonumber(data.github_team.reviewer[slug].id)]
      users = [for login in reviewers.value.users : tonumber(data.github_user.reviewer[login].id)]
    }
  }

  dynamic "deployment_branch_policy" {
    for_each = each.value.kind == "apply" ? [true] : []
    content {
      protected_branches     = false
      custom_branch_policies = true
    }
  }
}

resource "github_repository_environment_deployment_policy" "main" {
  for_each = { for name, environment in local.environments : name => environment if environment.kind == "apply" }

  repository     = github_repository.landingzone[each.value.workload].name
  environment    = github_repository_environment.landingzone[each.key].environment
  branch_pattern = "main"
}

resource "github_actions_environment_variable" "landingzone" {
  for_each = local.environment_variables

  repository    = github_repository.landingzone[each.value.workload].name
  environment   = github_repository_environment.landingzone[each.value.environment].environment
  variable_name = each.value.name
  value         = each.value.value
}

# The plan is handed to the apply encrypted with it (_tf-plan.yml): the same on both of a landing zone's environments.
resource "random_password" "tfplan" {
  for_each = { for key, lz in local.landingzones : key => lz if !lz.decommission }

  length  = 48
  special = false
}

resource "github_actions_environment_secret" "tfplan" {
  for_each = local.environments

  repository      = github_repository.landingzone[each.value.workload].name
  environment     = github_repository_environment.landingzone[each.key].environment
  secret_name     = "TFPLAN_PASSPHRASE"
  plaintext_value = random_password.tfplan[each.value.landingzone].result
}
