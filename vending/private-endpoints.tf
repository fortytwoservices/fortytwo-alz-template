# Private networking for the state accounts (customer.yaml private_networking; docs/configuration.md, "Private
# networking"), as launchpad's (launchpad/private-endpoints.tf):
# - private_endpoints: each landing zone's state account gets a private endpoint in the subnet private_endpoints of
#   the management network in primary_region, where the accounts are; its name in the Private Link zone
#   privatelink.blob.core.windows.net. The subnet is platform's (networks.tf), found here by its name in the
#   management subscription. Launchpad gives vending-apply the right to, on that subnet and zone only: a plan stops
#   while it hasn't yet.
# - public_network_access false: the accounts take nothing but their private endpoints. The landing zone repos'
#   workflows then run on self-hosted runners that reach the subnet (RUNS_ON, github.runner_labels).

locals {
  private_networking    = try(merge({}, local.customer.private_networking), {})
  private_endpoints     = try(tobool(local.private_networking.private_endpoints), false)
  public_network_access = try(tobool(local.private_networking.public_network_access), true)
  # private_endpoint_subnet_id is no longer read: a plan refuses it, so it isn't left in place.
  private_endpoint_subnet_given = try(local.private_networking.private_endpoint_subnet_id, null) != null

  # The private_endpoints subnet of the management network in primary_region, as found.
  private_endpoint_subnets_found = flatten([
    for network in try(data.azapi_resource_list.management_networks[0].output.networks, []) : coalesce(network.subnets, [])
    if lower(replace(network.location, " ", "")) == lower(local.location)
  ])
  private_endpoint_subnet_id = length(local.private_endpoint_subnets_found) == 1 ? local.private_endpoint_subnets_found[0] : ""
  private_endpoint_subnet_ok = local.private_endpoint_subnet_id != ""
  # Until the zone is found (and nothing uses it), an ID of the right form all the same, as the provider checks it.
  unused_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/unused/providers/Microsoft.Network/privateDnsZones/unused"

  runner_labels  = try(local.customer.github.runner_labels, ["ubuntu-latest"])
  hosted_runners = alltrue([for label in local.runner_labels : can(regex("^(ubuntu|windows|macos)-(latest|[0-9.]+)(-arm|-arm64|-large|-xlarge)?$", label))])

  # The zone: the one in private_dns_zones_resource_group_id, or platform's, found in connectivity by its name.
  private_dns_zones_setting = trimsuffix(try(tostring(local.private_networking.private_dns_zones_resource_group_id), ""), "/")
  private_dns_zones_ok      = local.private_dns_zones_setting == "" || can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+$", local.private_dns_zones_setting))
  private_dns_zone_found    = try(data.azapi_resource_list.blob_zones[0].output.zones, [])
  private_dns_zone_id = local.private_dns_zones_setting != "" ? (local.private_dns_zones_ok
    ? "${local.private_dns_zones_setting}/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net" : "") : try(coalesce(
      one([for id in local.private_dns_zone_found : id if strcontains(lower(id), "/resourcegroups/rg-privatedns-")]),
      local.private_dns_zone_found[0],
  ), "")

  # Launchpad's custom role for vending-apply on the subnet and the zone, by its ID.
  private_endpoints_role = uuidv5("url", "fortytwo-alz/${local.top_id}/private-endpoints")
  private_endpoints_rights = {
    for scope, list in data.azapi_resource_list.private_endpoints_rights : scope => anytrue([
      for role in try(list.output.roles, []) : endswith(lower(role), "/${local.private_endpoints_role}")
    ])
  }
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

# vending-apply's roles on the subnet and the zone: launchpad gives it the custom role on each.
data "azapi_resource_list" "private_endpoints_rights" {
  for_each = local.private_endpoints && local.private_endpoint_subnet_ok && local.private_dns_zone_id != "" ? {
    subnet = local.private_endpoint_subnet_id
    zone   = local.private_dns_zone_id
  } : {}

  type             = "Microsoft.Authorization/roleAssignments@2022-04-01"
  parent_id        = each.value
  query_parameters = { "$filter" = ["principalId eq '${data.azapi_resource.vending_apply.output.properties.principalId}'"] }

  response_export_values = {
    roles = "value[].properties.roleDefinitionId"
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
      error_message = "private_networking.private_endpoints needs the subnet private_endpoints in the management network in ${local.location}, where the landing zones' state accounts are. Platform makes it: customer.yaml's network.regions.${local.location}.management gives the network its range, platform.tfvars' platform_network_subnets[\"${local.location}/management\"] = { private_endpoints = \"<range>\" } the subnet. Apply platform, then launchpad, then vending."
    }
    precondition {
      condition     = local.private_dns_zones_ok
      error_message = "customer.yaml: private_networking.private_dns_zones_resource_group_id, ${local.private_dns_zones_setting}, isn't a resource group's ID: /subscriptions/<id>/resourceGroups/<group>."
    }
    precondition {
      condition     = !local.private_endpoints || !local.private_dns_zones_ok || try(data.azapi_resource.private_dns_zone[0].exists, false)
      error_message = local.private_dns_zones_setting != "" ? "customer.yaml: private_networking.private_dns_zones_resource_group_id has no zone privatelink.blob.core.windows.net (${local.private_dns_zone_id}), or vending-plan can't read it." : "No private DNS zone privatelink.blob.core.windows.net in the connectivity subscription: platform makes it (platform/dns.tf), or give the resource group of another in private_networking.private_dns_zones_resource_group_id."
    }
    precondition {
      condition     = !local.private_endpoints || length(local.private_endpoints_rights) == 0 || alltrue(values(local.private_endpoints_rights))
      error_message = "vending-apply hasn't the right yet to put private endpoints in the subnet private_endpoints of the management network in ${local.location} and their names in the zone: launchpad gives it (\"${local.prefix} state private endpoints\"). Run launchpad, then vending again."
    }
    precondition {
      condition     = local.public_network_access || local.private_endpoints
      error_message = "customer.yaml: private_networking.public_network_access false needs private_networking.private_endpoints true: without them, nothing could reach the state accounts."
    }
    precondition {
      condition     = local.public_network_access || !local.hosted_runners
      error_message = "customer.yaml: private_networking.public_network_access false needs github.runner_labels: self-hosted runners that reach the private endpoints. GitHub's hosted runners (${join(", ", local.runner_labels)}) can't."
    }
  }
}

# One for each landing zone's state account, decommissioned ones' too: their accounts stay.
resource "azapi_resource" "state_private_endpoint" {
  for_each = local.private_endpoints ? local.landingzones : {}

  type      = "Microsoft.Network/privateEndpoints@2024-05-01"
  name      = "pep-${each.value.storage_account}-blob"
  parent_id = local.state_resource_group_id
  location  = local.location
  tags      = local.tags[each.key]
  body = {
    properties = {
      subnet                     = { id = local.private_endpoint_subnet_id }
      customNetworkInterfaceName = "nic-pep-${each.value.storage_account}-blob"
      privateLinkServiceConnections = [{
        name       = "blob"
        properties = { privateLinkServiceId = azapi_resource.state[each.key].id, groupIds = ["blob"] }
      }]
    }
  }

  # A role launchpad has just given may take a few minutes to reach Azure Resource Manager.
  retry = { error_message_regex = ["AuthorizationFailed", "LinkedAuthorizationFailed"] }

  timeouts {
    create = "15m"
  }

  response_export_values = []

  depends_on = [terraform_data.private_networking]
}

# Each endpoint's name in the zone: <account>.privatelink.blob.core.windows.net, its private address.
resource "azapi_resource" "state_private_dns" {
  for_each = local.private_endpoints ? local.landingzones : {}

  type      = "Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01"
  name      = "default"
  parent_id = azapi_resource.state_private_endpoint[each.key].id
  body = {
    properties = {
      privateDnsZoneConfigs = [{
        name       = "privatelink-blob-core-windows-net"
        properties = { privateDnsZoneId = local.private_dns_zone_id }
      }]
    }
  }

  retry = { error_message_regex = ["AuthorizationFailed", "LinkedAuthorizationFailed"] }

  timeouts {
    create = "15m"
  }

  response_export_values = []
}
