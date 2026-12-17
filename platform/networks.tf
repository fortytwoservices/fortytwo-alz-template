# The management and identity networks: one for each range customer.yaml's network.regions gives (connectivity.tf),
# and none without. Each is like a landing zone's network:
# - its resource group and VNet in its own subscription (subscriptions.management or .identity), the hub's DNS servers
#   (its resolver), and for each subnet its own NSG (the ALZ policies deny a subnet without one on identity);
# - one route table for its subnets: everything (0.0.0.0/0) to the hub's firewall, with gateway route propagation off;
# - peering with its region's hub, both ways.
# The subnets: by default one, the whole range; or those platform.tfvars gives (platform_network_subnets).

locals {
  platform_network_details = {
    for key, network in local.platform_networks : key => merge(network, {
      suffix          = local.name_suffix[network.region]
      subscription_id = "/subscriptions/${try(local.subscriptions[network.role], "00000000-0000-0000-0000-000000000000")}"
      resource_group  = "rg-${network.role}-network-${local.name_suffix[network.region]}"
      name            = "vnet-${network.role}-${local.name_suffix[network.region]}"
      route_table     = "rt-${network.role}-${local.name_suffix[network.region]}"
      # Subnets by key: the default one is named after the network's role; others after their key and the role.
      subnets = {
        for name, prefix in lookup(var.platform_network_subnets, key, { default = network.range }) : name => {
          address_prefix = prefix
          name           = name == "default" ? "snet-${network.role}-${local.name_suffix[network.region]}" : "snet-${replace(name, "_", "-")}-${network.role}-${local.name_suffix[network.region]}"
          nsg            = name == "default" ? "nsg-${network.role}-${local.name_suffix[network.region]}" : "nsg-${replace(name, "_", "-")}-${network.role}-${local.name_suffix[network.region]}"
        }
      }
      hub = module.connectivity.connectivity.regions[network.region]
    }) if local.network_ok
  }

  # The subnets platform.tfvars gives, as numbers: first address and size.
  platform_subnet_ranges = {
    for cidr in toset(flatten([for subnets in values(var.platform_network_subnets) : values(subnets)])) : cidr => {
      bits  = tonumber(split("/", cidr)[1])
      first = sum([for i, octet in split(".", cidrhost(cidr, 0)) : tonumber(octet) * pow(256, 3 - i)])
      size  = pow(2, 32 - tonumber(split("/", cidr)[1]))
    }
    if can(regex("^[0-9]{1,3}(\\.[0-9]{1,3}){3}/[0-9]{1,2}$", cidr)) && try(cidrhost(cidr, 0) == split("/", cidr)[0], false)
  }
  platform_network_subnet_problems = compact(flatten([
    [for key in keys(var.platform_network_subnets) : contains(keys(local.platform_networks), key) ? "" :
    "platform.tfvars: platform_network_subnets has ${key}, but customer.yaml's network.regions gives it no range"],
    [for key, subnets in var.platform_network_subnets : !contains(keys(local.platform_networks), key) ? [] : [
      for name, prefix in subnets : (
        !contains(keys(local.platform_subnet_ranges), prefix) ? "platform.tfvars: platform_network_subnets[\"${key}\"].${name} ${prefix} is not an address range" :
        local.platform_subnet_ranges[prefix].bits > 29 ? "platform.tfvars: platform_network_subnets[\"${key}\"].${name} ${prefix} is smaller than a /29, the least a subnet takes" :
        !try(
          local.platform_subnet_ranges[prefix].first >= local.ranges[local.platform_networks[key].range].first &&
          local.platform_subnet_ranges[prefix].first + local.platform_subnet_ranges[prefix].size <= local.ranges[local.platform_networks[key].range].first + local.ranges[local.platform_networks[key].range].size,
        false) ? "platform.tfvars: platform_network_subnets[\"${key}\"].${name} ${prefix} is outside the network's range, ${local.platform_networks[key].range}" :
        join(", ", [
          for other, other_prefix in subnets : other if other != name && contains(keys(local.platform_subnet_ranges), other_prefix) && (
            local.platform_subnet_ranges[prefix].first < local.platform_subnet_ranges[other_prefix].first + local.platform_subnet_ranges[other_prefix].size &&
            local.platform_subnet_ranges[other_prefix].first < local.platform_subnet_ranges[prefix].first + local.platform_subnet_ranges[prefix].size
          )
        ]) != "" ? "platform.tfvars: platform_network_subnets[\"${key}\"].${name} ${prefix} overlaps another subnet" : ""
      )
    ]],
  ]))
}

resource "terraform_data" "platform_network_subnets" {
  input = var.platform_network_subnets

  lifecycle {
    precondition {
      condition     = length(local.platform_network_subnet_problems) == 0
      error_message = join("\n", local.platform_network_subnet_problems)
    }
  }
}

resource "azapi_resource" "platform_network_resource_group" {
  for_each = local.platform_network_details

  type      = "Microsoft.Resources/resourceGroups@2024-11-01"
  name      = each.value.resource_group
  parent_id = each.value.subscription_id
  location  = each.value.region
  tags      = local.tags

  response_export_values = []

  depends_on = [terraform_data.network, terraform_data.platform_network_subnets]
}

resource "azapi_resource" "platform_network_nsg" {
  for_each = merge([
    for key, network in local.platform_network_details : { for name, subnet in network.subnets : "${key}/${name}" => { network = key, name = subnet.nsg } }
  ]...)

  type      = "Microsoft.Network/networkSecurityGroups@2024-05-01"
  name      = each.value.name
  parent_id = azapi_resource.platform_network_resource_group[each.value.network].id
  location  = local.platform_network_details[each.value.network].region
  tags      = local.tags
  body      = { properties = {} }

  response_export_values = []
}

# Without a firewall in the hub, the subnets keep Azure's routes.
resource "azapi_resource" "platform_network_route_table" {
  for_each = { for key, network in local.platform_network_details : key => network if var.hubs[network.region].firewall != null }

  type      = "Microsoft.Network/routeTables@2024-05-01"
  name      = each.value.route_table
  parent_id = azapi_resource.platform_network_resource_group[each.key].id
  location  = each.value.region
  tags      = local.tags
  body = {
    properties = {
      disableBgpRoutePropagation = true
      routes = [{
        name = "default"
        properties = {
          addressPrefix    = "0.0.0.0/0"
          nextHopType      = "VirtualAppliance"
          nextHopIpAddress = each.value.hub.firewall_private_ip
        }
      }]
    }
  }

  response_export_values = []
}

resource "azapi_resource" "platform_network" {
  for_each = local.platform_network_details

  type      = "Microsoft.Network/virtualNetworks@2024-05-01"
  name      = each.value.name
  parent_id = azapi_resource.platform_network_resource_group[each.key].id
  location  = each.value.region
  tags      = local.tags
  body = {
    properties = {
      addressSpace = { addressPrefixes = [each.value.range] }
      dhcpOptions  = { dnsServers = coalesce(each.value.hub.dns_servers, []) }
      subnets = [
        for name, subnet in each.value.subnets : {
          name = subnet.name
          properties = merge(
            {
              addressPrefix        = subnet.address_prefix
              networkSecurityGroup = { id = azapi_resource.platform_network_nsg["${each.key}/${name}"].id }
            },
            var.hubs[each.value.region].firewall == null ? {} : {
              routeTable = { id = azapi_resource.platform_network_route_table[each.key].id }
            },
          )
        }
      ]
    }
  }

  response_export_values = []
}

# Peering with the region's hub, both ways: traffic the firewall forwards is let through. The hub has no VPN or
# ExpressRoute gateway yet (connectivity.tf keeps its subnet), so no gateway transit.
resource "azapi_resource" "platform_network_to_hub" {
  for_each = local.platform_network_details

  type      = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01"
  name      = "peer-${each.value.role}-${each.value.suffix}-hub"
  parent_id = azapi_resource.platform_network[each.key].id
  body = {
    properties = {
      remoteVirtualNetwork      = { id = each.value.hub.hub_virtual_network_id }
      allowVirtualNetworkAccess = true
      allowForwardedTraffic     = true
      allowGatewayTransit       = false
      useRemoteGateways         = false
    }
  }

  response_export_values = []
}

resource "azapi_resource" "platform_network_from_hub" {
  for_each = local.platform_network_details

  type      = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01"
  name      = "peer-hub-${each.value.role}-${each.value.suffix}"
  parent_id = each.value.hub.hub_virtual_network_id
  body = {
    properties = {
      remoteVirtualNetwork      = { id = azapi_resource.platform_network[each.key].id }
      allowVirtualNetworkAccess = true
      allowForwardedTraffic     = true
      allowGatewayTransit       = false
      useRemoteGateways         = false
    }
  }
  # Azure takes one change to a network's peerings at a time.
  retry = { error_message_regex = ["AnotherOperationInProgress", "ReferencedResourceNotProvisioned"] }

  response_export_values = []
}

# Each hub's management and identity ranges, as an IP group in the hub's resource group. Vending reads it to keep
# landing zones out of them.
resource "azapi_resource" "platform_network_ranges" {
  for_each = { for region, list in local.region_platform_ranges : region => list if length(list) > 0 }

  type      = "Microsoft.Network/ipGroups@2024-05-01"
  name      = "ipg-platform-${local.name_suffix[each.key]}"
  parent_id = "/subscriptions/${local.subscriptions.connectivity}/resourceGroups/rg-connectivity-${local.name_suffix[each.key]}"
  location  = each.key
  tags      = local.tags
  body = {
    properties = { ipAddresses = each.value }
  }

  response_export_values = []

  depends_on = [module.connectivity]
}
