# Launchpad's resource group and state account, made by prepare.sh and imported (imports.tf). The account holds the
# state of all three roots, one container each. Every identity reads or writes its own container only (roles.tf).
# Entra ID only: account keys and key-signed SAS are refused. Versions and soft delete keep earlier states.

resource "azapi_resource" "resource_group" {
  type      = "Microsoft.Resources/resourceGroups@2024-11-01"
  name      = local.launchpad.resource_group
  parent_id = local.management
  location  = local.launchpad.location
  tags      = local.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "state" {
  type      = "Microsoft.Storage/storageAccounts@2024-01-01"
  name      = local.launchpad.storage_account
  parent_id = azapi_resource.resource_group.id
  location  = local.launchpad.location
  tags      = local.tags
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

  # Every root's state is in it.
  lifecycle {
    prevent_destroy = true
  }

  depends_on = [terraform_data.private_networking]
}

# Every storage account comes with its blob service, so this sets it rather than creating it.
resource "azapi_update_resource" "blob_service" {
  type      = "Microsoft.Storage/storageAccounts/blobServices@2024-01-01"
  name      = "default"
  parent_id = azapi_resource.state.id
  body = {
    properties = {
      isVersioningEnabled            = true
      deleteRetentionPolicy          = { enabled = true, days = 30 }
      containerDeleteRetentionPolicy = { enabled = true, days = 30 }
    }
  }
}

# launchpad (made by prepare.sh, imported), platform and vending.
resource "azapi_resource" "container" {
  for_each = local.roots

  type      = "Microsoft.Storage/storageAccounts/blobServices/containers@2024-01-01"
  name      = each.key
  parent_id = "${azapi_resource.state.id}/blobServices/default"
  body      = { properties = { publicAccess = "None" } }

  depends_on = [azapi_update_resource.blob_service]

  lifecycle {
    prevent_destroy = true
  }
}
