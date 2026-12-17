# Each landing zone's plan and apply identities, in launchpad's identities group in the management subscription: in
# the landing zone's own subscription, its Owners could add a federated credential and sign in as them.
#
# Each trusts one workflow only: the landing zone repo's job in its GitHub environment, running the platform repo's
# reusable workflow from main. The repo is named by GitHub's immutable subject, repo:<organization>@<id>/<repo>@<id>, as
# launchpad's identities are: a repo deleted and made again under the same name isn't trusted. Vending sets the repo's OIDC subject to include job_workflow_ref (step 2e), so a
# workflow written in the landing zone repo can't sign in as them. A decommissioned landing zone loses both.

locals {
  # GitHub's spelling of the names: its OIDC subjects keep it, and Entra ID matches a subject exactly. customer.yaml's
  # may differ in case, which GitHub itself ignores.
  github_login           = data.github_organization.vending.login
  platform_repo_fullname = data.github_repository.platform.full_name

  identities = merge([
    for key, lz in local.landingzones : {
      for kind, workflow in { plan = "_tf-plan.yml", apply = "_tf-apply.yml" } : "${key}/${kind}" => {
        landingzone                = key
        kind                       = kind
        name                       = "id-${key}-${kind}"
        subject = join(":", [
          "repo:${local.github_login}@${data.github_organization.vending.id}/${github_repository.landingzone[lz.workload].name}@${github_repository.landingzone[lz.workload].repo_id}",
          "environment:${key}-${kind}",
          "job_workflow_ref:${local.platform_repo_fullname}/.github/workflows/${workflow}@refs/heads/main",
        ])
      }
    } if !lz.decommission
  ]...)
}

data "github_organization" "vending" {
  name         = local.github_organization
  summary_only = true # its ID and login only
}

data "github_repository" "platform" {
  full_name = "${local.github_organization}/${local.platform_repository}"
}

resource "azapi_resource" "identity" {
  for_each = local.identities

  type      = "Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31"
  name      = each.value.name
  parent_id = local.identities_resource_group_id
  location  = local.location
  tags      = local.tags[each.value.landingzone]

  response_export_values = ["properties.principalId", "properties.clientId"]
}

resource "azapi_resource" "federated_credential" {
  for_each = local.identities

  type      = "Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31"
  name      = "github-${each.value.kind}"
  parent_id = azapi_resource.identity[each.key].id
  body = {
    properties = {
      issuer    = "https://token.actions.githubusercontent.com"
      subject   = each.value.subject
      audiences = ["api://AzureADTokenExchange"]
    }
  }
}
