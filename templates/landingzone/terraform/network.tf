# This landing zone's network, which vending made and manages, looked up by name: Azure's current values, for
# information and as inputs to the workload's resources. Use local.network, for example:
#   local.network.subnets["private_endpoints"].id   a private endpoint's subnet
#   local.network.address_space, .dns_servers       the spoke's ranges, and the hub's DNS resolver
# Don't manage these resources here: they are vending's.

data "azapi_resource" "virtual_network" {
  type      = "Microsoft.Network/virtualNetworks@2024-05-01"
  name      = var.landingzone.network.virtual_network_name
  parent_id = "/subscriptions/${var.landingzone.subscription_id}/resourceGroups/${var.landingzone.network.resource_group_name}"

  response_export_values = {
    address_space = "properties.addressSpace.addressPrefixes"
    dns_servers   = "properties.dhcpOptions.dnsServers"
  }
}

data "azapi_resource" "subnet" {
  for_each = var.landingzone.network.subnets

  type      = "Microsoft.Network/virtualNetworks/subnets@2024-05-01"
  name      = each.value.name
  parent_id = data.azapi_resource.virtual_network.id

  response_export_values = {
    address_prefixes = "properties.addressPrefixes || [properties.addressPrefix]"
  }
}

data "azapi_resource" "network_security_group" {
  for_each = { for key, subnet in var.landingzone.network.subnets : key => subnet if subnet.network_security_group_name != null }

  type      = "Microsoft.Network/networkSecurityGroups@2024-05-01"
  name      = each.value.network_security_group_name
  parent_id = data.azapi_resource.virtual_network.parent_id

  response_export_values = []
}

data "azapi_resource" "route_table" {
  for_each = { for key, subnet in var.landingzone.network.subnets : key => subnet if subnet.route_table_name != null }

  type      = "Microsoft.Network/routeTables@2024-05-01"
  name      = each.value.route_table_name
  parent_id = data.azapi_resource.virtual_network.parent_id

  response_export_values = {
    routes = "properties.routes[].{name: name, address_prefix: properties.addressPrefix, next_hop_type: properties.nextHopType, next_hop_ip_address: properties.nextHopIpAddress}"
  }
}

locals {
  network = {
    resource_group_id    = data.azapi_resource.virtual_network.parent_id
    resource_group_name  = var.landingzone.network.resource_group_name
    virtual_network_id   = data.azapi_resource.virtual_network.id
    virtual_network_name = data.azapi_resource.virtual_network.name
    address_space        = data.azapi_resource.virtual_network.output.address_space
    dns_servers          = coalesce(data.azapi_resource.virtual_network.output.dns_servers, [])

    subnets = {
      for key, subnet in data.azapi_resource.subnet : key => {
        id                        = subnet.id
        name                      = subnet.name
        address_prefixes          = subnet.output.address_prefixes
        network_security_group_id = try(data.azapi_resource.network_security_group[key].id, null)
        route_table_id            = try(data.azapi_resource.route_table[key].id, null)
        routes                    = try(data.azapi_resource.route_table[key].output.routes, [])
      }
    }
  }
}
