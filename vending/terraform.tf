terraform {
  required_version = ">= 1.17, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.13"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.4"
    }
    github = {
      source  = "integrations/github"
      version = "~> 6.6"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.13"
    }
  }

  # Vending's state account, made by launchpad. The pipeline passes the account, container and key with -backend-config, from the
  # GitHub environment's variables (TFSTATE_*).
  backend "azurerm" {
    use_azuread_auth = true
  }
}
