locals {
  # The customer: tenant, subscriptions, regions, naming, GitHub organization (docs/configuration.md).
  customer = yamldecode(file("${path.root}/../config/customer.yaml"))
  github   = local.customer.github
  prefix   = tostring(local.customer.prefix)
  region   = local.customer.primary_region

  # This repo, the platform repo. Its workflows sign in to Azure as the identities below.
  organization = local.github.organization
  repository   = local.github.repository

  # GitHub Team allows no reviewers on an environment in a private repo: there an apply runs as soon as it starts, and
  # github.apply_on_push false makes a person start it.
  team = try(local.github.plan, "enterprise") == "team"
  # Whether a push to main applies each root, or only plans it (github.apply_on_push, default true):
  # one true or false for all three, or one for each.
  apply_on_push = {
    for root in local.roots : root => coalesce(
      try(tobool(local.github.apply_on_push), null), try(tobool(local.github.apply_on_push[root]), null), true
    )
  }
  reviewer_teams = toset(try(local.github.reviewers.teams, []))
  reviewer_users = toset(try(local.github.reviewers.users, []))
  # Someone other than its author approves a pull request to main (github.require_approval, default true). Before it
  # was a boolean, customer.yaml gave the number, github.required_approvals: still read when require_approval isn't set.
  required_approvals = try(local.github.require_approval, try(local.github.required_approvals, 1) > 0) ? 1 : 0
  admins_bypass      = try(local.github.admins_bypass, false)
  # Every workflow runs on a runner with all these labels. Default: GitHub's hosted runners.
  runner_labels = try(local.github.runner_labels, ["ubuntu-latest"])
  # Only labels of GitHub's own hosted images (ubuntu-latest, ubuntu-24.04, windows-2025, macos-15-arm64 and so on):
  # those runners are on the internet, and can't reach a state account without public access.
  hosted_runners = alltrue([for label in local.runner_labels : can(regex("^(ubuntu|windows|macos)-(latest|[0-9.]+)(-arm|-arm64|-large|-xlarge)?$", label))])

  # Private networking (customer.yaml private_networking, private-endpoints.tf): a private endpoint for each state
  # account, then no public access. Read with defaults; the checks in private-endpoints.tf refuse what isn't valid.
  private_networking    = try(merge({}, local.customer.private_networking), {})
  private_endpoints     = try(tobool(local.private_networking.private_endpoints), false)
  public_network_access = try(tobool(local.private_networking.public_network_access), true)
  # private_endpoint_subnet_id: one subnet's ID for every region, or a subnet's ID by region.
  private_endpoint_subnet_setting    = try(local.private_networking.private_endpoint_subnet_id, null)
  private_endpoint_subnets_by_region = local.private_endpoint_subnet_setting != null && can(keys(local.private_endpoint_subnet_setting))
  private_endpoint_subnet_map = local.private_endpoint_subnets_by_region ? {
    for region in keys(local.private_endpoint_subnet_setting) : region => try(tostring(local.private_endpoint_subnet_setting[region]), "")
  } : {}
  private_endpoint_subnet_all = local.private_endpoint_subnets_by_region || local.private_endpoint_subnet_setting == null ? "" : try(tostring(local.private_endpoint_subnet_setting), "")
  # The sync keeps templates/ (the landing zone template) up to date, unless the customer has made it its own.
  sync_templates = try(local.customer.fortytwo.sync_templates, true)

  tenant_id = local.customer.tenant_id
  # identity is optional: left out, empty or a placeholder (00000000-0000-0000-0000-...) while identity isn't deployed.
  subscriptions = {
    for name, id in local.customer.subscriptions : name => "/subscriptions/${lower(id)}"
    if name != "identity" || (try(id, null) != null && !startswith(try(id, ""), "00000000-0000-0000-0000-"))
  }
  management   = local.subscriptions.management
  connectivity = local.subscriptions.connectivity
  # The top group: its display name, by default the customer's name; its ID, the same with hyphens for spaces.
  # The top management group's ID. A customer.yaml from before top_management_group_id gave its display name as
  # top_management_group (or only name), with the ID the same but - for spaces.
  top_id    = tostring(try(local.customer.top_management_group_id, replace(try(local.customer.top_management_group, local.customer.name), " ", "-")))
  top_group = "/providers/Microsoft.Management/managementGroups/${local.top_id}"
  tags      = { ManagedBy = "fortytwo-alz", Component = "launchpad" }

  # What launchpad/prepare.sh made before the first run, in the management subscription. launchpad: in customer.yaml
  # overrides the names: prepare.sh writes the state account's there when its default name is taken.
  launchpad = {
    resource_group  = try(local.customer.launchpad.resource_group, "rg-${local.prefix}-launchpad")
    storage_account = try(local.customer.launchpad.storage_account, "st${local.prefix}launchpadprod")
    location        = try(local.customer.launchpad.location, local.region)
  }
  resource_group_id = "${local.management}/resourceGroups/${local.launchpad.resource_group}"

  # The landing zones' identities and state accounts, made by vending (landingzones.tf).
  landingzone_identities_resource_group = try(local.customer.launchpad.landingzone_identities_resource_group, "rg-landingzone-identities-${local.prefix}-prod")
  landingzone_state_resource_group      = try(local.customer.launchpad.landingzone_state_resource_group, "rg-landingzone-state-${local.prefix}-prod")
  storage_id                            = "${local.resource_group_id}/providers/Microsoft.Storage/storageAccounts/${local.launchpad.storage_account}"

  # Three roots, each with a plan identity (read only, any branch) and an apply identity (main, after review), and a
  # GitHub environment for each, of the same name: launchpad-plan, launchpad-apply, platform-plan and so on.
  roots = toset(["launchpad", "platform", "vending"])
  environments = {
    for pair in setproduct(local.roots, ["plan", "apply"]) : "${pair[0]}-${pair[1]}" => { root = pair[0], kind = pair[1] }
  }
  identity_names = { for key, _ in local.environments : key => "id-${local.prefix}-${key}" }

  # GitHub's immutable subject, repo:<organization>@<id>/<repository>@<id>, which a renamed or recreated repo doesn't
  # inherit. gh api repos/<organization>/<repository>/actions/oidc/customization/sub prints the prefix GitHub issues.
  # The names are GitHub's, as it spells them: customer.yaml's may differ in case, which GitHub ignores but Entra ID's
  # match of the subject doesn't.
  subject_prefix = "repo:${data.github_organization.this.login}@${data.github_organization.this.id}/${data.github_repository.this.name}@${data.github_repository.this.repo_id}"

  # What each environment's workflows read (docs/workflows.md). Each root has its own container in launchpad's account.
  variable_names = ["AZURE_TENANT_ID", "AZURE_SUBSCRIPTION_ID", "AZURE_CLIENT_ID", "TFSTATE_RESOURCE_GROUP", "TFSTATE_STORAGE_ACCOUNT", "TFSTATE_CONTAINER", "TFSTATE_KEY"]
  environment_variables = merge([
    for key, environment in local.environments : {
      for name, value in {
        AZURE_TENANT_ID         = local.tenant_id
        AZURE_SUBSCRIPTION_ID   = trimprefix(local.management, "/subscriptions/")
        AZURE_CLIENT_ID         = azapi_resource.identity[key].output.properties.clientId
        TFSTATE_RESOURCE_GROUP  = local.launchpad.resource_group
        TFSTATE_STORAGE_ACCOUNT = local.launchpad.storage_account
        TFSTATE_CONTAINER       = environment.root
        TFSTATE_KEY             = "${environment.root}.tfstate"
      } : "${key}/${name}" => { environment = key, name = name, value = value }
    }
  ]...)
  # Read by the plan (_tf-plan.yml): false, and a push to main only plans the root.
  plan_variables = {
    for key, environment in local.environments : "${key}/APPLY_ON_PUSH" => {
      environment = key, name = "APPLY_ON_PUSH", value = tostring(local.apply_on_push[environment.root])
    } if environment.kind == "plan"
  }
}

data "github_organization" "this" {
  name         = local.organization
  summary_only = true # its ID only
}

data "github_repository" "this" {
  full_name = "${local.organization}/${local.repository}"
}

# Settings checked before anything is planned.
resource "terraform_data" "customer" {
  input = local.prefix

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z0-9]{2,8}$", local.prefix))
      error_message = "customer.yaml: prefix must be 2 to 8 lower-case letters and digits."
    }
    precondition {
      condition = alltrue([
        for name in ["management", "connectivity"] :
        can(regex("^[0-9a-fA-F-]{36}$", local.customer.subscriptions[name])) && !startswith(local.customer.subscriptions[name], "00000000-0000-0000-0000-")
      ])
      error_message = "customer.yaml: subscriptions needs the IDs of management and connectivity (identity is optional)."
    }
    precondition {
      condition     = can(regex("^[A-Za-z0-9._()-]{1,90}$", local.top_id)) && !endswith(local.top_id, ".")
      error_message = "customer.yaml: top_management_group_id, ${local.top_id}, must be the top management group's ID (not its display name): only letters, digits and - _ . ( ), at most 90, not ending in a period."
    }
    precondition {
      condition     = can(regex("^[0-9a-fA-F-]{36}$", local.tenant_id))
      error_message = "customer.yaml: tenant_id must be the tenant's ID."
    }
    precondition {
      condition     = try(local.repository != "", false)
      error_message = "customer.yaml: github.repository must name this repo."
    }
    precondition {
      condition = can(tobool(try(local.github.apply_on_push, true))) || try(alltrue([
        for root, value in local.github.apply_on_push : contains(local.roots, root) && can(tobool(value))
      ]), false)
      error_message = "customer.yaml: github.apply_on_push is true or false, or launchpad, platform and vending, each true or false."
    }
    precondition {
      condition     = local.team || length(local.reviewer_teams) + length(local.reviewer_users) > 0
      error_message = "customer.yaml: github.reviewers is empty. On GitHub Enterprise every apply needs someone to approve it."
    }
  }
}
