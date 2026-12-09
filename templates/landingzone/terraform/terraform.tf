terraform {
  required_version = ">= 1.17, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.13"
    }
  }

  # The environment's own state account. The pipeline passes it with -backend-config, from the GitHub environment's
  # variables.
  backend "azurerm" {
    use_azuread_auth = true
  }
}
