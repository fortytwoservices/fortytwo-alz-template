# Private networking for the state accounts (customer.yaml private_networking; docs/configuration.md, "Private
# networking"):
# - private_endpoints: launchpad's state account gets a private endpoint in the subnet private_endpoints of the
#   management network in its region (launchpad.location, by default primary_region), its name in the Private Link
#   zone privatelink.blob.core.windows.net (platform's, in connectivity, or the one in
#   private_dns_zones_resource_group_id). Vending does the same for each landing zone's state account, in
#   primary_region: launchpad gives vending-apply the right to, on that subnet and the zone only.
#   The subnet is platform's (networks.tf): customer.yaml's network.regions.<region>.management gives the network its
#   range, platform.tfvars' platform_network_subnets["<region>/management"].private_endpoints the subnet its own. It
#   is found here by its name in the management subscription; the plan stops until platform has made it.
# - public_network_access false, once the private endpoints are there: the state accounts take nothing else. Every
#   workflow, the landing zone repos' too, must then run on a self-hosted runner that reaches the subnet and resolves
#   the zone (github.runner_labels).

locals {
  # Each state account's region, and the private_endpoints subnet of the management network there, as found.
  private_endpoint_regions = { launchpad = local.launchpad.location, landingzones = local.region }
  private_endpoint_subnets_found = {
    for region in distinct(values(local.private_endpoint_regions)) : region => flatten([
      for network in try(data.azapi_resource_list.management_networks[0].output.networks, []) : coalesce(network.subnets, [])
      if lower(replace(network.location, " ", "")) == lower(region)
    ])
  }
  private_endpoint_subnet_ids = {
    for use, region in local.private_endpoint_regions : use => length(local.private_endpoint_subnets_found[region]) == 1 ? local.private_endpoint_subnets_found[region][0] : ""
  }
  private_endpoint_regions_missing = distinct([for use, region in local.private_endpoint_regions : region if local.private_endpoint_subnet_ids[use] == ""])
  private_endpoint_subnet_ok       = length(local.private_endpoint_regions_missing) == 0
  private_endpoint_subnet_id       = local.private_endpoint_subnet_ids.launchpad
  # Until the subnet is found (and nothing uses it), an ID of the right form all the same, as the provider checks it.
  unused_id                     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/unused/providers/Microsoft.Network/virtualNetworks/unused/subnets/unused"
  landingzone_subnet_id         = local.private_endpoint_subnet_ok ? local.private_endpoint_subnet_ids.landingzones : local.unused_id
  private_endpoint_subscription = local.management

  # The zone: the one in private_dns_zones_resource_group_id, or platform's, found in connectivity by its name.
  private_dns_zones_setting = trimsuffix(try(tostring(local.private_networking.private_dns_zones_resource_group_id), ""), "/")
  private_dns_zones_ok      = local.private_dns_zones_setting == "" || can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+$", local.private_dns_zones_setting))
  private_dns_zone_found    = try(data.azapi_resource_list.blob_zones[0].output.zones, [])
  private_dns_zone_id = local.private_dns_zones_setting != "" ? (local.private_dns_zones_ok
    ? "${local.private_dns_zones_setting}/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net" : "") : try(coalesce(
      one([for id in local.private_dns_zone_found : id if strcontains(lower(id), "/resourcegroups/rg-privatedns-")]),
      local.private_dns_zone_found[0],
  ), "")
  private_dns_zone_subscription = try(join("/", slice(split("/", local.private_dns_zone_id), 0, 3)), local.private_endpoint_subscription)

  # The custom role vending-apply gets on the subnet and the zone. Vending finds it by the same ID.
  private_endpoints_role = uuidv5("url", "fortytwo-alz/${local.top_id}/private-endpoints")

  # The state account's approved private endpoints, before its public access is turned off.
  state_private_endpoints_approved = try(data.azapi_resource_list.state_private_endpoint_connections[0].output.approved, [])
}

# The management networks and their private_endpoints subnets (platform's, networks.tf), by their names.
data "azapi_resource_list" "management_networks" {
  count = local.private_endpoints ? 1 : 0

  type      = "Microsoft.Network/virtualNetworks@2024-05-01"
  parent_id = local.management

  response_export_values = {
    networks = "value[?starts_with(name, 'vnet-management-')].{location: location, subnets: properties.subnets[?starts_with(name, 'snet-private-endpoints-management-')].id}"
  }
}

data "azapi_resource_list" "blob_zones" {
  count = local.private_endpoints && local.private_dns_zones_setting == "" ? 1 : 0

  type      = "Microsoft.Network/privateDnsZones@2024-06-01"
  parent_id = local.connectivity

  response_export_values = {
    zones = "value[?name == 'privatelink.blob.core.windows.net'].id"
  }
}

data "azapi_resource" "private_dns_zone" {
  count = local.private_endpoints && local.private_dns_zone_id != "" ? 1 : 0

  type             = "Microsoft.Network/privateDnsZones@2024-06-01"
  resource_id      = local.private_dns_zone_id != "" ? local.private_dns_zone_id : local.unused_id
  ignore_not_found = true

  response_export_values = []
}

data "azapi_resource_list" "state_private_endpoint_connections" {
  count = local.public_network_access ? 0 : 1

  type      = "Microsoft.Storage/storageAccounts/privateEndpointConnections@2024-01-01"
  parent_id = local.storage_id

  response_export_values = {
    approved = "value[?properties.privateLinkServiceConnectionState.status == 'Approved'].id"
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
      condition     = !local.private_endpoints || local.private_endpoint_subnet_ok
      error_message = "private_networking.private_endpoints needs the subnet private_endpoints in the management network in ${join(" and ", local.private_endpoint_regions_missing)}, where ${local.launchpad.location == local.region ? "launchpad's and the landing zones' state accounts are" : "launchpad's (${local.launchpad.location}) or the landing zones' (${local.region}) state accounts are"}. Platform makes it: customer.yaml's network.regions.<region>.management gives the network its range, platform.tfvars' platform_network_subnets[\"<region>/management\"] = { private_endpoints = \"<range>\" } the subnet. Apply platform, then launchpad."
    }
    precondition {
      condition     = local.private_dns_zones_ok
      error_message = "customer.yaml: private_networking.private_dns_zones_resource_group_id, ${local.private_dns_zones_setting}, isn't a resource group's ID: /subscriptions/<id>/resourceGroups/<group>."
    }
    precondition {
      condition     = !local.private_endpoints || !local.private_dns_zones_ok || try(data.azapi_resource.private_dns_zone[0].exists, false)
      error_message = local.private_dns_zones_setting != "" ? "customer.yaml: private_networking.private_dns_zones_resource_group_id has no zone privatelink.blob.core.windows.net (${local.private_dns_zone_id}), or launchpad-plan can't read it." : "No private DNS zone privatelink.blob.core.windows.net in the connectivity subscription: platform makes it (platform/dns.tf), or give the resource group of another in private_networking.private_dns_zones_resource_group_id."
    }
    precondition {
      condition     = local.public_network_access || local.private_endpoints
      error_message = "customer.yaml: private_networking.public_network_access false needs private_networking.private_endpoints true: without them, nothing could reach the state accounts."
    }
    precondition {
      condition     = local.public_network_access || !local.hosted_runners
      error_message = "customer.yaml: private_networking.public_network_access false needs github.runner_labels: self-hosted runners that reach the private endpoints. GitHub's hosted runners (${join(", ", local.runner_labels)}) can't."
    }
    precondition {
      condition     = local.public_network_access || length(local.state_private_endpoints_approved) > 0
      error_message = "customer.yaml: private_networking.public_network_access false, but ${local.launchpad.storage_account} has no approved private endpoint yet. Apply private_networking.private_endpoints first, check that the runners resolve ${local.launchpad.storage_account}.blob.core.windows.net to its private address, then turn off public access."
    }
  }
}

resource "azapi_resource" "state_private_endpoint" {
  count = local.private_endpoints ? 1 : 0

  type      = "Microsoft.Network/privateEndpoints@2024-05-01"
  name      = "pep-${local.launchpad.storage_account}-blob"
  parent_id = azapi_resource.resource_group.id
  location  = local.launchpad.location
  tags      = local.tags
  body = {
    properties = {
      subnet                     = { id = local.private_endpoint_subnet_id }
      customNetworkInterfaceName = "nic-pep-${local.launchpad.storage_account}-blob"
      privateLinkServiceConnections = [{
        name       = "blob"
        properties = { privateLinkServiceId = azapi_resource.state.id, groupIds = ["blob"] }
      }]
    }
  }

  response_export_values = []

  depends_on = [terraform_data.private_networking]
}

# The endpoint's name in the zone: <account>.privatelink.blob.core.windows.net, its private address.
resource "azapi_resource" "state_private_dns" {
  count = local.private_endpoints ? 1 : 0

  type      = "Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01"
  name      = "default"
  parent_id = azapi_resource.state_private_endpoint[0].id
  body = {
    properties = {
      privateDnsZoneConfigs = [{
        name       = "privatelink-blob-core-windows-net"
        properties = { privateDnsZoneId = local.private_dns_zone_id }
      }]
    }
  }

  response_export_values = []
}

# What vending-apply may do on the subnet and the zone: put a private endpoint in the one, and its name in the other.
resource "azapi_resource" "private_endpoints_role" {
  count = local.private_endpoints ? 1 : 0

  type      = "Microsoft.Authorization/roleDefinitions@2022-04-01"
  name      = local.private_endpoints_role
  parent_id = local.private_endpoint_subscription
  body = {
    properties = {
      roleName    = "${local.prefix} state private endpoints"
      description = "Fortytwo ALZ vending: put the landing zones' state accounts' private endpoints in the subnet, and their names in the zone."
      type        = "CustomRole"
      permissions = [{
        actions = [
          "Microsoft.Network/virtualNetworks/subnets/read",
          "Microsoft.Network/virtualNetworks/subnets/join/action",
          "Microsoft.Network/privateDnsZones/read",
          "Microsoft.Network/privateDnsZones/join/action",
        ]
        notActions = []
      }]
      assignableScopes = distinct([local.private_endpoint_subscription, local.private_dns_zone_subscription])
    }
  }

  response_export_values = []

  depends_on = [terraform_data.private_networking]
}
