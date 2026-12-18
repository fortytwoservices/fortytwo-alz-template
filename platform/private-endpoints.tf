# Private networking for platform's own services (customer.yaml private_networking; docs/configuration.md, "Private
# networking"), the same settings launchpad and vending follow for the state accounts:
# - private_endpoints: every service in private_endpoint_services gets a private endpoint in the subnet
#   private_endpoints of the management network in its region (region, by default primary_region; networks.tf), its
#   name in its Private Link zones (dns.tf, or the ones in private_dns_zones_resource_group_id). The subnet is one of
#   platform_network_subnets["<region>/management"], given by hand: there must be room for it in the network's range.
# - public_network_access false, once those endpoints are there and approved: the services take nothing else.
#
# Platform makes no such service yet. One it makes later sets its public access from the settings, and gets its
# private endpoint from an entry in private_endpoint_services. A key vault, for example:
#
#   resource "azapi_resource" "key_vault" {
#     ...
#     body = { properties = merge({ ... }, local.key_vault_network) }
#   }
#   private_endpoint_services = {
#     key_vault = { resource_id = local.key_vault_id, service = "key_vault" }   # region: by default primary_region
#   }
#
# with the vault's ID built from its name (known when planning, so the checks run then), and the vault in
# service_private_endpoint's depends_on.

locals {
  # The services that get a private endpoint, by key: resource_id; service, a key of private_link_services; and
  # optionally region, the service's, when not primary_region.
  private_endpoint_services = {}

  # What each kind of service's private endpoint connects to (its group ID) and the Private Link zones it puts its
  # names in. Each zone must be set to true in dns.tf.
  private_link_services = {
    key_vault    = { group_id = "vault", zones = ["privatelink.vaultcore.azure.net"] }
    storage_blob = { group_id = "blob", zones = ["privatelink.blob.core.windows.net"] }
  }

  # A key vault's network settings, for its body's properties. Microsoft's trusted services, such as Azure Backup,
  # still reach it (bypass), with their own Entra ID rights.
  key_vault_network = {
    publicNetworkAccess = local.public_network_access ? "Enabled" : "Disabled"
    networkAcls = {
      bypass              = "AzureServices"
      defaultAction       = local.public_network_access ? "Allow" : "Deny"
      ipRules             = []
      virtualNetworkRules = []
    }
  }

  # The settings, read with defaults; the checks below refuse what isn't valid.
  private_networking    = try(merge({}, local.customer.private_networking), {})
  private_endpoints     = try(tobool(local.private_networking.private_endpoints), false)
  public_network_access = try(tobool(local.private_networking.public_network_access), true)
  # private_endpoint_subnet_id is no longer read: a plan refuses it, so it isn't left in place.
  private_endpoint_subnet_given = try(local.private_networking.private_endpoint_subnet_id, null) != null

  # The zones: platform's own (dns.tf), or those in private_dns_zones_resource_group_id.
  private_dns_zones_setting = trimsuffix(try(tostring(local.private_networking.private_dns_zones_resource_group_id), ""), "/")
  private_dns_zones_ok      = local.private_dns_zones_setting == "" || can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+$", local.private_dns_zones_setting))

  runner_labels  = try(local.customer.github.runner_labels, ["ubuntu-latest"])
  hosted_runners = alltrue([for label in local.runner_labels : can(regex("^(ubuntu|windows|macos)-(latest|[0-9.]+)(-arm|-arm64|-large|-xlarge)?$", label))])

  # Each service's region, and each region's private_endpoints subnet: management's, from platform_network_subnets.
  service_regions = { for key, service in local.private_endpoint_services : key => try(coalesce(service.region, local.region), local.region) }
  private_endpoint_subnet_ids = {
    for key, network in local.platform_network_details : network.region => join("/", [
      network.subscription_id, "resourceGroups", network.resource_group, "providers/Microsoft.Network/virtualNetworks", network.name,
      "subnets", network.subnets["private_endpoints"].name,
    ]) if network.role == "management" && contains(keys(network.subnets), "private_endpoints")
  }

  # Each service's private endpoint: in its own resource group, named after it and its group ID.
  service_private_endpoints = {
    for key, service in local.private_endpoint_services : key => {
      resource_id    = service.resource_id
      group_id       = local.private_link_services[service.service].group_id
      zones          = local.private_link_services[service.service].zones
      resource_group = join("/", slice(split("/", service.resource_id), 0, 5))
      name           = "pep-${element(split("/", service.resource_id), -1)}-${local.private_link_services[service.service].group_id}"
      region         = local.service_regions[key]
      # The subnet private_endpoints of its region's management network, when there is one (networks.tf).
      subnet_id = try(local.private_endpoint_subnet_ids[local.service_regions[key]], "")
    }
  }
  # The regions of services without a private_endpoints subnet.
  private_endpoint_regions_missing = distinct([for service in local.service_private_endpoints : service.region if service.subnet_id == ""])
  service_zones_missing = distinct(flatten([
    for service in local.service_private_endpoints : [
      for zone in service.zones : zone if local.private_dns_zones_setting == "" && !contains(local.private_dns_zones, zone)
    ]
  ]))
  private_dns_zone_ids = {
    for zone in distinct(flatten([for service in local.service_private_endpoints : service.zones])) : zone => (
      local.private_dns_zones_setting != ""
      ? "${local.private_dns_zones_setting}/providers/Microsoft.Network/privateDnsZones/${zone}"
      : try(azapi_resource.private_dns_zone[zone].id, "")
    )
  }

  # The services whose private endpoint isn't there and approved yet, before their public access is turned off.
  service_private_endpoints_not_approved = [
    for key, endpoint in data.azapi_resource.service_private_endpoint : key
    if !endpoint.exists || try(endpoint.output.status, "") != "Approved"
  ]
}

data "azapi_resource" "private_dns_zone" {
  for_each = local.private_endpoints && local.private_dns_zones_setting != "" && local.private_dns_zones_ok ? local.private_dns_zone_ids : {}

  type             = "Microsoft.Network/privateDnsZones@2024-06-01"
  resource_id      = each.value
  ignore_not_found = true

  response_export_values = []
}

# Each service's private endpoint as it is in Azure, before its public access is turned off.
data "azapi_resource" "service_private_endpoint" {
  for_each = local.public_network_access ? {} : local.service_private_endpoints

  type             = "Microsoft.Network/privateEndpoints@2024-05-01"
  resource_id      = "${each.value.resource_group}/providers/Microsoft.Network/privateEndpoints/${each.value.name}"
  ignore_not_found = true

  response_export_values = {
    status = "properties.privateLinkServiceConnections[0].properties.privateLinkServiceConnectionState.status"
  }
}

# The settings, checked before anything is planned.
resource "terraform_data" "private_networking" {
  input = { private_endpoints = local.private_endpoints, public_network_access = local.public_network_access }

  lifecycle {
    precondition {
      condition = alltrue([
        can(tobool(try(local.private_networking.private_endpoints, false))),
        can(tobool(try(local.private_networking.public_network_access, true))),
      ])
      error_message = "customer.yaml: private_networking.private_endpoints and private_networking.public_network_access are true or false."
    }
    precondition {
      condition     = !local.private_endpoint_subnet_given
      error_message = "customer.yaml: private_networking.private_endpoint_subnet_id is no longer used: take it away. The private endpoints go in the subnet private_endpoints of the management network in their region (docs/configuration.md, \"Private networking\")."
    }
    precondition {
      condition     = !local.private_endpoints || length(local.private_endpoint_regions_missing) == 0
      error_message = "private_networking.private_endpoints needs the subnet private_endpoints in the management network in ${join(" and ", local.private_endpoint_regions_missing)}, where platform has a service with a private endpoint: customer.yaml's network.regions.<region>.management gives the network its range, platform.tfvars' platform_network_subnets[\"<region>/management\"] = { private_endpoints = \"<range>\" } the subnet, with room for it in that range."
    }
    precondition {
      condition     = local.private_dns_zones_ok
      error_message = "customer.yaml: private_networking.private_dns_zones_resource_group_id, ${local.private_dns_zones_setting}, isn't a resource group's ID: /subscriptions/<id>/resourceGroups/<group>."
    }
    precondition {
      condition     = local.public_network_access || local.private_endpoints
      error_message = "customer.yaml: private_networking.public_network_access false needs private_networking.private_endpoints true: without them, nothing could reach the services."
    }
    precondition {
      condition     = local.public_network_access || !local.hosted_runners
      error_message = "customer.yaml: private_networking.public_network_access false needs github.runner_labels: self-hosted runners that reach the private endpoints. GitHub's hosted runners (${join(", ", local.runner_labels)}) can't."
    }
    precondition {
      condition     = !local.private_endpoints || length(local.service_zones_missing) == 0
      error_message = "platform/dns.tf: set ${join(", ", local.service_zones_missing)} to true in private_link_zones: platform's private endpoints put their names there."
    }
    precondition {
      condition     = !local.private_endpoints || alltrue([for zone in data.azapi_resource.private_dns_zone : zone.exists])
      error_message = "customer.yaml: private_networking.private_dns_zones_resource_group_id lacks one of the zones ${join(", ", keys(local.private_dns_zone_ids))}, or platform-plan can't read it."
    }
    precondition {
      condition     = local.public_network_access || length(local.service_private_endpoints_not_approved) == 0
      error_message = "customer.yaml: private_networking.public_network_access false, but these have no approved private endpoint yet: ${join(", ", local.service_private_endpoints_not_approved)}. Apply private_networking.private_endpoints first, then turn off public access."
    }
  }
}

resource "azapi_resource" "service_private_endpoint" {
  for_each = local.private_endpoints ? local.service_private_endpoints : {}

  type      = "Microsoft.Network/privateEndpoints@2024-05-01"
  name      = each.value.name
  parent_id = each.value.resource_group
  location  = each.value.region
  tags      = local.tags
  body = {
    properties = {
      subnet                     = { id = each.value.subnet_id }
      customNetworkInterfaceName = "nic-${each.value.name}"
      privateLinkServiceConnections = [{
        name       = each.value.group_id
        properties = { privateLinkServiceId = each.value.resource_id, groupIds = [each.value.group_id] }
      }]
    }
  }

  response_export_values = []

  # After the checks, the subnet (in its network), and every service in private_endpoint_services: their IDs are built
  # from names.
  depends_on = [terraform_data.private_networking, azapi_resource.platform_network]
}

# The endpoint's names in its zones, with its private addresses.
resource "azapi_resource" "service_private_dns" {
  for_each = local.private_endpoints ? local.service_private_endpoints : {}

  type      = "Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01"
  name      = "default"
  parent_id = azapi_resource.service_private_endpoint[each.key].id
  body = {
    properties = {
      privateDnsZoneConfigs = [for zone in each.value.zones : {
        name       = replace(zone, ".", "-")
        properties = { privateDnsZoneId = local.private_dns_zone_ids[zone] }
      }]
    }
  }

  response_export_values = []
}
