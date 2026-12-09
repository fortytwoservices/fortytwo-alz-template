terraform {
  required_version = ">= 1.17, < 2.0"

  required_providers {
    alz = {
      source  = "Azure/alz"
      version = "~> 0.22.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.13"
    }
  }

  # Platform's state account, made by launchpad. The pipeline passes the account, container and key with -backend-config, from the
  # GitHub environment's variables (TFSTATE_*).
  backend "azurerm" {
    use_azuread_auth = true
  }
}
