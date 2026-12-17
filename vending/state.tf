# Each landing zone's state account, holding its one state file, in launchpad's state group in the management
# subscription. Entra ID only, versions and soft delete, like launchpad's. A decommissioned landing zone keeps it.
#
# Its plan identity may only read the state, and Terraform's backend writes an empty state the first time it meets a
# key. So vending's apply writes it: the output seed_states (_tf-apply.yml, "Seed empty states").

locals {
  state_container = "tfstate"
  state_key       = "terraform.tfstate"
}

resource "azapi_resource" "state" {
  for_each = local.landingzones

  type      = "Microsoft.Storage/storageAccounts@2024-01-01"
  name      = each.value.storage_account
  parent_id = local.state_resource_group_id
  location  = local.location
  tags      = local.tags[each.key]
  body = {
    kind = "StorageV2"
    sku  = { name = "Standard_ZRS" }
    properties = {
      allowSharedKeyAccess         = false
      defaultToOAuthAuthentication = true
      allowBlobPublicAccess        = false
      allowCrossTenantReplication  = false
      isLocalUserEnabled           = false
      minimumTlsVersion            = "TLS1_2"
      supportsHttpsTrafficOnly     = true
      # Disabled: only through its private endpoint (private-endpoints.tf).
      publicNetworkAccess = local.public_network_access ? "Enabled" : "Disabled"
    }
  }

  depends_on = [terraform_data.private_networking]
}

# Every storage account comes with its blob service, so this sets it rather than creating it.
resource "azapi_update_resource" "state_blob_service" {
  for_each = local.landingzones

  type      = "Microsoft.Storage/storageAccounts/blobServices@2024-01-01"
  name      = "default"
  parent_id = azapi_resource.state[each.key].id
  body = {
    properties = {
      isVersioningEnabled            = true
      deleteRetentionPolicy          = { enabled = true, days = 30 }
      containerDeleteRetentionPolicy = { enabled = true, days = 30 }
    }
  }
}

resource "azapi_resource" "state_container" {
  for_each = local.landingzones

  type      = "Microsoft.Storage/storageAccounts/blobServices/containers@2024-01-01"
  name      = local.state_container
  parent_id = "${azapi_resource.state[each.key].id}/blobServices/default"
  body      = { properties = { publicAccess = "None" } }

  depends_on = [azapi_update_resource.state_blob_service]
}
