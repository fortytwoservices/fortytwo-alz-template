# Azure: OIDC in the pipeline (the launchpad identities), the Azure CLI locally. Every resource names its
# subscription through its parent ID, so the provider's default subscription does not matter.
provider "azapi" {}

# GitHub: the customer's deploy App, as GITHUB_TOKEN (read-only for plans). It sets up this repo: its
# environments, variables, secrets and rules.
provider "github" {
  owner = local.customer.github.organization
}
