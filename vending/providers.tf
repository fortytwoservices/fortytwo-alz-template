# Azure: OIDC in the pipeline (the vending identities), the Azure CLI locally.
provider "azapi" {}

# GitHub: the customer's deploy App, as GITHUB_TOKEN (read-only for plans). It makes the landing zone repos, their
# environments, variables and workflow files.
provider "github" {
  owner = local.customer.github.organization
}
