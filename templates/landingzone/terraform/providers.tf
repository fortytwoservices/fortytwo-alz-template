# Signs in with the Azure CLI locally, and with OIDC in the pipeline: the plan identity for plans, the apply identity
# for applies. The pipeline sets ARM_TENANT_ID, ARM_CLIENT_ID, ARM_USE_OIDC and ARM_SUBSCRIPTION_ID from the GitHub
# environment; every provider here reads them.

provider "azapi" {
  subscription_id = var.landingzone.subscription_id
}

provider "azurerm" {
  features {}

  subscription_id = var.landingzone.subscription_id

  # Entra ID for storage data (blobs, queues, tables), not account keys: it works where shared keys are turned off.
  storage_use_azuread = true

  # Vending registered the subscription's resource providers. azurerm would otherwise register its own list on every
  # run, which the plan identity, Reader, may not do.
  resource_provider_registrations = "none"
}

# Entra ID. The landing zone's identities have no Microsoft Graph permissions: reading or managing users, groups or
# apps needs a permission granted to them by an administrator.
provider "azuread" {}
