# Platform's hubs, found in the connectivity subscription by name: each region's hub network, its landing zones'
# address ranges (the IP group ipg-landingzones-<suffix>: the region's range, from customer.yaml's network), its
# firewall and its DNS resolver. A region without a hub network and ranges has no hub.

data "azapi_resource_list" "hub_networks" {
  type      = "Microsoft.Network/virtualNetworks@2024-05-01"
  parent_id = local.connectivity

  response_export_values = {
    hubs = "value[?starts_with(name, 'vnet-hub-')].{id: id, name: name, location: location, address_space: properties.addressSpace.addressPrefixes, gateway_ip_configurations: properties.subnets[?name == 'GatewaySubnet'].properties.ipConfigurations[]}"
  }
}

data "azapi_resource_list" "landingzone_ranges" {
  type      = "Microsoft.Network/ipGroups@2024-05-01"
  parent_id = local.connectivity

  response_export_values = {
    ranges = "value[?starts_with(name, 'ipg-landingzones-')].{name: name, location: location, ranges: properties.ipAddresses}"
  }
}

# The management and identity networks' ranges (the IP groups ipg-platform-<suffix>, from customer.yaml's network):
# landing zones keep out of them.
data "azapi_resource_list" "platform_ranges" {
  type      = "Microsoft.Network/ipGroups@2024-05-01"
  parent_id = local.connectivity

  response_export_values = {
    ranges = "value[?starts_with(name, 'ipg-platform-')].properties.ipAddresses[]"
  }
}

data "azapi_resource_list" "firewalls" {
  type      = "Microsoft.Network/azureFirewalls@2024-05-01"
  parent_id = local.connectivity

  response_export_values = {
    firewalls = "value[?starts_with(name, 'afw-hub-')].{location: location, private_ip: properties.ipConfigurations[0].properties.privateIPAddress, policy_id: properties.firewallPolicy.id}"
  }
}

data "azapi_resource_list" "dns_resolvers" {
  type      = "Microsoft.Network/dnsResolvers@2022-07-01"
  parent_id = local.connectivity

  response_export_values = {
    resolvers = "value[?starts_with(name, 'dnspr-hub-')].{id: id, location: location}"
  }
}

# Each resolver's inbound endpoint: the address the spokes use as their DNS server.
data "azapi_resource_list" "dns_inbound_endpoints" {
  for_each = { for resolver in data.azapi_resource_list.dns_resolvers.output.resolvers : resolver.location => resolver.id }

  type      = "Microsoft.Network/dnsResolvers/inboundEndpoints@2022-07-01"
  parent_id = each.value

  response_export_values = {
    addresses = "value[].properties.ipConfigurations[].privateIpAddress"
  }
}

locals {
  firewalls = { for firewall in data.azapi_resource_list.firewalls.output.firewalls : firewall.location => firewall }
  # Every management and identity network's range, in every region.
  platform_ranges = compact(try(flatten([data.azapi_resource_list.platform_ranges.output.ranges]), []))

  # By region: the hub's network, its landing zones' ranges, its firewall's private address and policy (null without
  # a firewall), the DNS servers for its spokes (the resolver's inbound address; empty without one: Azure's DNS), and
  # whether it has a VPN or ExpressRoute gateway the spokes may use.
  hubs = {
    for hub in data.azapi_resource_list.hub_networks.output.hubs : hub.location => {
      id                  = hub.id
      name                = hub.name
      address_space       = hub.address_space
      firewall_private_ip = try(local.firewalls[hub.location].private_ip, null)
      firewall_policy_id  = try(local.firewalls[hub.location].policy_id, null)
      dns_servers         = try(data.azapi_resource_list.dns_inbound_endpoints[hub.location].output.addresses, [])
      has_gateway         = length(coalesce(hub.gateway_ip_configurations, [])) > 0
      landingzone_ranges = flatten([
        for group in data.azapi_resource_list.landingzone_ranges.output.ranges : group.ranges if group.location == hub.location
      ])
    }
    if contains(values(local.platform_name_suffix), trimprefix(hub.name, "vnet-hub-"))
  }
}
