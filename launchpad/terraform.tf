terraform {
  required_version = ">= 1.17, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.13"
    }
    github = {
      source  = "integrations/github"
      version = "~> 6.6"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # Launchpad's own state account, made by hand (docs/launchpad-setup.md). The pipeline passes the account, container
  # and key with -backend-config, from the GitHub environment's variables (TFSTATE_*).
  backend "azurerm" {
    use_azuread_auth = true
  }
}
