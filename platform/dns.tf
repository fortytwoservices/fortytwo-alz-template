# Private DNS: the Private Link zones and the customer's own zones, in one resource group in the connectivity subscription,
# each linked to every hub. The DNS resolver in the hub answers for them, for the spokes and later for on-premises.

locals {
  # Every Private Link zone the ALZ DNS policy (Deploy-Private-DNS-Zones) knows. Set a zone to true when a landing zone
  # needs private endpoints for that service. A private endpoint whose zone is false still works, but the policy can't
  # register its name, and its remediation reports the missing zone.
  # Regional zones carry the primary region's name, or Azure Backup's code for it.
  private_link_zones = {
    "privatelink-global.wvd.microsoft.com"                                            = false
    "privatelink.1.azurestaticapps.net"                                               = false
    "privatelink.2.azurestaticapps.net"                                               = false
    "privatelink.3.azurestaticapps.net"                                               = false
    "privatelink.4.azurestaticapps.net"                                               = false
    "privatelink.5.azurestaticapps.net"                                               = false
    "privatelink.adf.azure.com"                                                       = false
    "privatelink.afs.azure.net"                                                       = false
    "privatelink.agentsvc.azure-automation.net"                                       = local.private_endpoints # Azure Monitor (monitor.tf)
    "privatelink.analysis.windows.net"                                                = false
    "privatelink.analytics.cosmos.azure.com"                                          = false
    "privatelink.api.adu.microsoft.com"                                               = false
    "privatelink.api.azureml.ms"                                                      = false
    "privatelink.attest.azure.net"                                                    = false
    "privatelink.azconfig.io"                                                         = false
    "privatelink.azure-api.net"                                                       = false
    "privatelink.azure-automation.net"                                                = false
    "privatelink.azure-devices-provisioning.net"                                      = false
    "privatelink.azure-devices.net"                                                   = false
    "privatelink.azurecr.io"                                                          = false
    "privatelink.azuredatabricks.net"                                                 = false
    "privatelink.azurehdinsight.net"                                                  = false
    "privatelink.azurehealthcareapis.com"                                             = false
    "privatelink.azureiotcentral.com"                                                 = false
    "privatelink.azurestaticapps.net"                                                 = false
    "privatelink.azuresynapse.net"                                                    = false
    "privatelink.azurewebsites.net"                                                   = false
    "privatelink.batch.azure.com"                                                     = false
    "privatelink.blob.core.windows.net"                                               = true
    "privatelink.cassandra.cosmos.azure.com"                                          = false
    "privatelink.cognitiveservices.azure.com"                                         = false
    "privatelink.database.windows.net"                                                = false
    "privatelink.datafactory.azure.net"                                               = false
    "privatelink.dev.azuresynapse.net"                                                = false
    "privatelink.dfs.core.windows.net"                                                = false
    "privatelink.dicom.azurehealthcareapis.com"                                       = false
    "privatelink.digitaltwins.azure.net"                                              = false
    "privatelink.directline.botframework.com"                                         = false
    "privatelink.documents.azure.com"                                                 = false
    "privatelink.dp.kubernetesconfiguration.azure.com"                                = false
    "privatelink.eventgrid.azure.net"                                                 = false
    "privatelink.fabric.microsoft.com"                                                = false
    "privatelink.file.core.windows.net"                                               = false
    "privatelink.grafana.azure.com"                                                   = false
    "privatelink.gremlin.cosmos.azure.com"                                            = false
    "privatelink.guestconfiguration.azure.com"                                        = false
    "privatelink.his.arc.azure.com"                                                   = false
    "privatelink.managedhsm.azure.net"                                                = false
    "privatelink.mariadb.database.azure.com"                                          = false
    "privatelink.media.azure.net"                                                     = false
    "privatelink.mongo.cosmos.azure.com"                                              = false
    "privatelink.mongocluster.cosmos.azure.com"                                       = false
    "privatelink.monitor.azure.com"                                                   = local.private_endpoints # Azure Monitor (monitor.tf)
    "privatelink.mysql.database.azure.com"                                            = false
    "privatelink.notebooks.azure.net"                                                 = false
    "privatelink.ods.opinsights.azure.com"                                            = local.private_endpoints # Azure Monitor (monitor.tf)
    "privatelink.oms.opinsights.azure.com"                                            = local.private_endpoints # Azure Monitor (monitor.tf)
    "privatelink.openai.azure.com"                                                    = false
    "privatelink.pbidedicated.windows.net"                                            = false
    "privatelink.postgres.cosmos.azure.com"                                           = false
    "privatelink.postgres.database.azure.com"                                         = false
    "privatelink.prod.migration.windowsazure.com"                                     = false
    "privatelink.purview-service.microsoft.com"                                       = false
    "privatelink.purview.azure.com"                                                   = false
    "privatelink.purviewstudio.azure.com"                                             = false
    "privatelink.queue.core.windows.net"                                              = false
    "privatelink.redis.azure.net"                                                     = false
    "privatelink.redis.cache.windows.net"                                             = false
    "privatelink.redisenterprise.cache.azure.net"                                     = false
    ("privatelink.${local.backup_region_code[local.region]}.backup.windowsazure.com") = false
    "privatelink.search.windows.net"                                                  = false
    "privatelink.service.signalr.net"                                                 = false
    "privatelink.servicebus.windows.net"                                              = false
    "privatelink.services.ai.azure.com"                                               = false
    "privatelink.siterecovery.windowsazure.com"                                       = false
    "privatelink.sql.azuresynapse.net"                                                = false
    ("privatelink.${local.region}.azmk8s.io")                                         = false
    ("privatelink.${local.region}.azurecontainerapps.io")                             = false
    ("privatelink.${local.region}.kusto.windows.net")                                 = false
    ("privatelink.${local.region}.prometheus.monitor.azure.com")                      = false
    "privatelink.table.core.windows.net"                                              = false
    "privatelink.table.cosmos.azure.com"                                              = false
    "privatelink.tip1.powerquery.microsoft.com"                                       = false
    "privatelink.token.botframework.com"                                              = false
    "privatelink.ts.eventgrid.azure.net"                                              = false
    "privatelink.vaultcore.azure.net"                                                 = true
    "privatelink.web.core.windows.net"                                                = false
    "privatelink.webpubsub.azure.com"                                                 = false
    "privatelink.wvd.microsoft.com"                                                   = false
  }

  # Azure Backup's code for each region, in its Private Link zone.
  backup_region_code = {
    northeurope   = "ne"
    norwayeast    = "noe"
    norwaywest    = "now"
    swedencentral = "sdc"
    westeurope    = "we"
  }

  # The zones to create: the Private Link zones set to true, and the customer's own (tfvars: private_dns.zones).
  private_dns_zones = toset(concat([for zone, enabled in local.private_link_zones : zone if enabled], var.private_dns.zones))
}

# Governance's DNS policy points at this resource group (local.private_dns_resource_group, governance.tf).
resource "azapi_resource" "private_dns_resource_group" {
  type      = "Microsoft.Resources/resourceGroups@2024-11-01"
  name      = local.private_dns_resource_group
  parent_id = "/subscriptions/${local.subscriptions.connectivity}"
  location  = local.region
  tags      = local.tags

  response_export_values = []
}

resource "azapi_resource" "private_dns_zone" {
  for_each = local.private_dns_zones

  type      = "Microsoft.Network/privateDnsZones@2024-06-01"
  name      = each.key
  parent_id = azapi_resource.private_dns_resource_group.id
  location  = "global"
  tags      = local.tags

  response_export_values = []
}

resource "azapi_resource" "private_dns_zone_link" {
  for_each = { for pair in setproduct(local.private_dns_zones, keys(var.hubs)) : "${pair[0]}/${pair[1]}" => { zone = pair[0], region = pair[1] } }

  type      = "Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01"
  name      = "vnet-hub-${local.name_suffix[each.value.region]}"
  parent_id = azapi_resource.private_dns_zone[each.value.zone].id
  location  = "global"
  tags      = local.tags
  body = {
    properties = {
      virtualNetwork      = { id = module.connectivity.connectivity.regions[each.value.region].hub_virtual_network_id }
      registrationEnabled = false
      # A Private Link zone answers only for the endpoints in it. A name it doesn't have, such as another tenant's
      # storage account with a private endpoint of its own (GitHub's, for the workflows' artifacts), is looked up on
      # the internet instead of failing. The customer's own zones answer for themselves.
      resolutionPolicy = contains(keys(local.private_link_zones), each.value.zone) ? "NxDomainRedirect" : "Default"
    }
  }

  response_export_values = []
}

# The resource group and the zones kept were made by the hub module until 2026-12-10. Their links are made again, with the
# hub's name.
moved {
  from = module.connectivity.azapi_resource.private_dns_resource_group[0]
  to   = azapi_resource.private_dns_resource_group
}

moved {
  from = module.connectivity.module.private_dns_zones["swedencentral"].module.avm_res_network_privatednszone["azure_storage_blob"].azapi_resource.private_dns_zone
  to   = azapi_resource.private_dns_zone["privatelink.blob.core.windows.net"]
}

moved {
  from = module.connectivity.module.private_dns_zones["swedencentral"].module.avm_res_network_privatednszone["azure_key_vault"].azapi_resource.private_dns_zone
  to   = azapi_resource.private_dns_zone["privatelink.vaultcore.azure.net"]
}
