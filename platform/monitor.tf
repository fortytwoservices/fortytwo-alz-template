# Private ingestion for the central Log Analytics workspace (customer.yaml private_networking; docs/configuration.md,
# "Private networking"). Machines send their logs through a private endpoint; people still query from anywhere, with
# their Entra ID rights:
# - private_endpoints: an Azure Monitor Private Link Scope (AMPLS) with the workspace and a data collection endpoint
#   in it, and its private endpoint in private_endpoint_subnet_id (private-endpoints.tf), with its names in the five
#   zones Azure Monitor uses (dns.tf turns them on).
# - public_network_access false, once that endpoint is approved: the workspace and the endpoint take no ingestion from
#   the internet. Querying stays public.
#
# The scope's access modes are Open: a network that resolves through the hub still reaches Azure Monitor resources
# outside the scope, such as the landing zones' Application Insights, on their public endpoints. Azure Monitor's
# names are shared by every resource, so one scope serves every network that resolves through the hub.

locals {
  monitor_names = {
    private_link_scope       = "ampls-management-${local.name_suffix[local.region]}"
    data_collection_endpoint = "dce-management-${local.name_suffix[local.region]}"
  }
  # Their IDs, from their names: known when planning, so that private-endpoints.tf's checks run then.
  monitor_ids = {
    private_link_scope       = "${local.management_resource_group_id}/providers/Microsoft.Insights/privateLinkScopes/${local.monitor_names.private_link_scope}"
    data_collection_endpoint = "${local.management_resource_group_id}/providers/Microsoft.Insights/dataCollectionEndpoints/${local.monitor_names.data_collection_endpoint}"
  }

  # The scope's private endpoint (private-endpoints.tf).
  monitor_private_endpoint_services = local.private_endpoints ? {
    azure_monitor = { resource_id = local.monitor_ids.private_link_scope, service = "azure_monitor" }
  } : {}
}

resource "azapi_resource" "monitor_private_link_scope" {
  count = local.private_endpoints ? 1 : 0

  type      = "Microsoft.Insights/privateLinkScopes@2021-07-01-preview"
  name      = local.monitor_names.private_link_scope
  parent_id = azapi_resource.management_resource_group.id
  location  = "global"
  tags      = local.tags
  body = {
    properties = {
      accessModeSettings = { ingestionAccessMode = "Open", queryAccessMode = "Open", exclusions = [] }
    }
  }

  response_export_values = []
}

# Where the Azure Monitor Agent fetches its configuration from, privately. Machines must be associated with it
# (docs/configuration.md, "Private networking").
resource "azapi_resource" "data_collection_endpoint" {
  count = local.private_endpoints ? 1 : 0

  type      = "Microsoft.Insights/dataCollectionEndpoints@2023-03-11"
  name      = local.monitor_names.data_collection_endpoint
  parent_id = azapi_resource.management_resource_group.id
  location  = local.region
  tags      = local.tags
  body = {
    properties = {
      networkAcls = { publicNetworkAccess = local.public_network_access ? "Enabled" : "Disabled" }
    }
  }

  response_export_values = []
}

resource "azapi_resource" "monitor_private_link_scoped" {
  for_each = local.private_endpoints ? {
    workspace                = local.management_ids.workspace
    data_collection_endpoint = local.monitor_ids.data_collection_endpoint
  } : {}

  type      = "Microsoft.Insights/privateLinkScopes/scopedResources@2021-07-01-preview"
  name      = element(split("/", each.value), -1)
  parent_id = azapi_resource.monitor_private_link_scope[0].id
  body = {
    properties = { linkedResourceId = each.value }
  }

  response_export_values = []

  depends_on = [module.management, azapi_resource.data_collection_endpoint]
}
