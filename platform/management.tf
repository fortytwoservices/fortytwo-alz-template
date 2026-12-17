# Management: the central Log Analytics workspace, the Azure Monitor Agent's identity and the data collection rules
# the ALZ policies point machines at (az-tf-mlz-management).

locals {
  # Management's names. The ALZ policies take these resources' IDs, so they are known before management is applied.
  management_names = {
    resource_group  = "rg-management-${local.name_suffix[local.region]}"
    workspace       = "log-management-${local.name_suffix[local.region]}"
    ama_identity    = "id-ama-${local.name_suffix[local.region]}"
    change_tracking = "dcr-changetracking-${local.name_suffix[local.region]}"
    vm_insights     = "dcr-vminsights-${local.name_suffix[local.region]}"
    defender_sql    = "dcr-defendersql-${local.name_suffix[local.region]}"
  }
  management_resource_group_id = "/subscriptions/${local.subscriptions.management}/resourceGroups/${local.management_names.resource_group}"
  management_ids = {
    workspace       = "${local.management_resource_group_id}/providers/Microsoft.OperationalInsights/workspaces/${local.management_names.workspace}"
    ama_identity    = "${local.management_resource_group_id}/providers/Microsoft.ManagedIdentity/userAssignedIdentities/${local.management_names.ama_identity}"
    change_tracking = "${local.management_resource_group_id}/providers/Microsoft.Insights/dataCollectionRules/${local.management_names.change_tracking}"
    vm_insights     = "${local.management_resource_group_id}/providers/Microsoft.Insights/dataCollectionRules/${local.management_names.vm_insights}"
    defender_sql    = "${local.management_resource_group_id}/providers/Microsoft.Insights/dataCollectionRules/${local.management_names.defender_sql}"
  }
}

resource "azapi_resource" "management_resource_group" {
  type      = "Microsoft.Resources/resourceGroups@2024-11-01"
  name      = local.management_names.resource_group
  parent_id = "/subscriptions/${local.subscriptions.management}"
  location  = local.region
  tags      = local.tags

  response_export_values = []
}

module "management" {
  source = "git::https://github.com/fortytwoservices/az-tf-mlz-management.git?ref=v0.2.0"

  name      = local.management_names.workspace
  parent_id = azapi_resource.management_resource_group.id
  location  = local.region
  tags      = local.tags

  retention_in_days = var.management_log_analytics_workspace.retention_in_days
  daily_quota_gb    = var.management_log_analytics_workspace.daily_quota_gb

  # Private ingestion (monitor.tf): with public_network_access false, machines send only through the private
  # endpoint. Querying stays public: people query from the portal with their Entra ID rights.
  public_network_access_for_ingestion = local.public_network_access ? "Enabled" : "Disabled"
  public_network_access_for_query     = "Enabled"

  user_assigned_identity = { name = local.management_names.ama_identity }
  data_collection_rules = {
    change_tracking = { name = local.management_names.change_tracking }
    vm_insights     = { name = local.management_names.vm_insights }
    defender_sql    = { name = local.management_names.defender_sql }
  }
}
