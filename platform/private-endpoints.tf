# Private networking for platform's own services (customer.yaml private_networking; docs/configuration.md, "Private
# networking"), the same settings launchpad and vending follow for the state accounts:
# - private_endpoints: every service in private_endpoint_services gets a private endpoint in
#   private_endpoint_subnet_id, its name in its Private Link zones (dns.tf, or the ones in
#   private_dns_zones_resource_group_id). With a subnet by region, each goes in its service's region's subnet
#   (region, by default primary_region), never another's.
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
  # private_endpoint_subnet_id: one subnet's ID for every region, or a subnet's ID by region.
  subnet_id_pattern                  = "(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+/providers/Microsoft\\.Network/virtualNetworks/[^/]+/subnets/[^/]+$"
  private_endpoint_subnet_setting    = try(local.private_networking.private_endpoint_subnet_id, null)
  private_endpoint_subnets_by_region = local.private_endpoint_subnet_setting != null && can(keys(local.private_endpoint_subnet_setting))
  private_endpoint_subnet_map = local.private_endpoint_subnets_by_region ? {
    for region in keys(local.private_endpoint_subnet_setting) : region => try(tostring(local.private_endpoint_subnet_setting[region]), "")
  } : {}
  private_endpoint_subnet_all = local.private_endpoint_subnets_by_region || local.private_endpoint_subnet_setting == null ? "" : try(tostring(local.private_endpoint_subnet_setting), "")
  private_endpoint_subnet_ok = local.private_endpoint_subnets_by_region ? length(local.private_endpoint_subnet_map) > 0 && alltrue([
    for id in values(local.private_endpoint_subnet_map) : can(regex(local.subnet_id_pattern, id))
  ]) : can(regex(local.subnet_id_pattern, local.private_endpoint_subnet_all))
  # Where the subnet isn't given (and nothing uses them), an ID of the right form all the same.
  unused_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/unused/providers/Microsoft.Network/virtualNetworks/unused/subnets/unused"

  # The zones: platform's own (dns.tf), or those in private_dns_zones_resource_group_id.
  private_dns_zones_setting = trimsuffix(try(tostring(local.private_networking.private_dns_zones_resource_group_id), ""), "/")
  private_dns_zones_ok      = local.private_dns_zones_setting == "" || can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+$", local.private_dns_zones_setting))

  runner_labels  = try(local.customer.github.runner_labels, ["ubuntu-latest"])
  hosted_runners = alltrue([for label in local.runner_labels : can(regex("^(ubuntu|windows|macos)-(latest|[0-9.]+)(-arm|-arm64|-large|-xlarge)?$", label))])

  # Each service's private endpoint: in its own resource group, named after it and its group ID.
  service_private_endpoints = {
    for key, service in local.private_endpoint_services : key => {
      resource_id    = service.resource_id
      group_id       = local.private_link_services[service.service].group_id
      zones          = local.private_link_services[service.service].zones
      resource_group = join("/", slice(split("/", service.resource_id), 0, 5))
      name           = "pep-${element(split("/", service.resource_id), -1)}-${local.private_link_services[service.service].group_id}"
      region         = try(coalesce(service.region, local.region), local.region)
      # Its region's subnet, or the one for every region.
      subnet_id = local.private_endpoint_subnets_by_region ? lookup(local.private_endpoint_subnet_map, try(coalesce(service.region, local.region), local.region), "") : local.private_endpoint_subnet_all
    }
  }
  # The regions of services without a subnet; the subnets read: each one used.
  private_endpoint_regions_missing = distinct([for service in local.service_private_endpoints : service.region if service.subnet_id == ""])
  private_endpoint_subnets_used = local.private_endpoints && local.private_endpoint_subnet_ok && length(local.private_endpoint_regions_missing) == 0 ? toset([
    for service in local.service_private_endpoints : service.subnet_id
  ]) : toset([])
  private_endpoint_subnets_missing = [
    for id in local.private_endpoint_subnets_used : id if !try(data.azapi_resource.private_endpoint_subnet[id].exists, false)
  ]
  # By region: a subnet whose network is in another region than its service.
  private_endpoint_subnets_misplaced = local.private_endpoint_subnets_by_region ? distinct([
    for service in local.service_private_endpoints : "${service.region}: ${service.subnet_id} is in ${data.azapi_resource.private_endpoint_network[service.subnet_id].location}"
    if contains(local.private_endpoint_subnets_used, service.subnet_id) && lower(replace(try(data.azapi_resource.private_endpoint_network[service.subnet_id].location, service.region), " ", "")) != lower(service.region)
  ]) : []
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

data "azapi_resource" "private_endpoint_subnet" {
  for_each = local.private_endpoint_subnets_used

  type             = "Microsoft.Network/virtualNetworks/subnets@2024-05-01"
  resource_id      = each.key
  ignore_not_found = true

  response_export_values = []
}

# A private endpoint goes in its subnet's network's region.
data "azapi_resource" "private_endpoint_network" {
  for_each = local.private_endpoint_subnets_used

  type             = "Microsoft.Network/virtualNetworks@2024-05-01"
  resource_id      = join("/", slice(split("/", each.key), 0, 9))
  ignore_not_found = true

  response_export_values = []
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
      condition     = !local.private_endpoints || local.private_endpoint_subnet_ok
      error_message = "customer.yaml: private_networking.private_endpoints needs private_networking.private_endpoint_subnet_id: a subnet's resource ID, /subscriptions/<id>/resourceGroups/<group>/providers/Microsoft.Network/virtualNetworks/<network>/subnets/<subnet>, for every region, or one by region: { <region>: <subnet's ID>, ... }."
    }
    precondition {
      condition     = !local.private_endpoints || !local.private_endpoint_subnet_ok || length(local.private_endpoint_regions_missing) == 0
      error_message = "customer.yaml: private_networking.private_endpoint_subnet_id has no subnet for ${join(", ", local.private_endpoint_regions_missing)}, where platform has a service with a private endpoint: each endpoint goes in its service's region."
    }
    precondition {
      condition     = length(local.private_endpoint_subnets_misplaced) == 0
      error_message = "customer.yaml: private_networking.private_endpoint_subnet_id, by region, gives a subnet in another region: ${join("; ", local.private_endpoint_subnets_misplaced)}."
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
      condition     = length(local.private_endpoint_subnets_missing) == 0
      error_message = "customer.yaml: private_networking.private_endpoint_subnet_id: ${join(", ", local.private_endpoint_subnets_missing)} doesn't exist, or platform-plan can't read it: a subnet must be in a subscription below ${local.top_id}."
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
  location  = data.azapi_resource.private_endpoint_network[each.value.subnet_id].location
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

  # After the checks, and after every service in private_endpoint_services: their IDs are built from names.
  depends_on = [terraform_data.private_networking]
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
