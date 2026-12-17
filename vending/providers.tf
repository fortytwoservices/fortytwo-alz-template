# Azure: OIDC in the pipeline (the vending identities), the Azure CLI locally.
provider "azapi" {}

# Entra ID: the landing zones' groups. The vending identities' Graph permissions are granted by hand
# (docs/launchpad-setup.md): apply Group.Create and User.ReadBasic.All, plan Group.Read.All and User.ReadBasic.All.
provider "azuread" {
  tenant_id = local.customer.tenant_id
}

# GitHub: the customer's deploy App, as GITHUB_TOKEN (read-only for plans). It makes the landing zone repos, their
# environments, variables and workflow files.
provider "github" {
  owner = local.customer.github.organization
}
