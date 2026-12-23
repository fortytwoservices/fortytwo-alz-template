# Each landing zone's subscription and network (Azure/avm-ptn-alz-sub-vending), for each file in landingzones/:
# - the subscription moved into its archetype's management group (or <top>-decommissioned), resource providers
#   registered, tagged, and renamed to lz-<workload>-<env> unless rename_subscription is false. Vending never
#   creates or cancels a subscription;
# - the network's resource group, the VNet (DNS servers: the hub's resolver), and for each subnet its own NSG and
#   route table. The route table sends everything (0.0.0.0/0) to the hub's firewall, with gateway route propagation
#   off, plus the subnet's own routes;
# - peering with the region's hub, both ways.
# Names use the subnet's key with hyphens for underscores (private_endpoints: snet-private-endpoints-app1-dev).
# A sandbox is isolated: no peering, no route tables. A decommissioned landing zone keeps only its subscription,
# moved into <top>-decommissioned.

locals {
  tags = {
    for key, lz in local.landingzones : key => {
      ManagedBy   = "fortytwo-alz"
      Component   = "vending"
      Workload    = lz.workload
      Environment = lz.environment
      Owner       = lz.owner
    }
  }

  # Whether a landing zone has a network, and its hub (null for a sandbox, or a region without one).
  has_network = { for key, lz in local.landingzones : key => lz.address_space != null && !lz.decommission }

  # The network's names: the module makes them, and LANDINGZONE hands them to the landing zone's repo (github.tf).
  network_names = {
    for key, lz in local.landingzones : key => {
      resource_group_name  = "rg-network-${lz.name_suffix}"
      virtual_network_name = "vnet-${lz.name_suffix}"
      subnets = {
        for name, subnet in lz.subnets : name => {
          name                        = "snet-${replace(name, "_", "-")}-${lz.name_suffix}"
          network_security_group_name = "nsg-${replace(name, "_", "-")}-${lz.name_suffix}"
          route_table_name            = lz.connected ? "rt-${replace(name, "_", "-")}-${lz.name_suffix}" : null
        }
      }
    }
  }
  hub = { for key, lz in local.landingzones : key => lz.connected ? try(local.hubs[lz.region], null) : null }

  # Each subnet's routes: everything to the hub's firewall, then the subnet's own. A next hop is firewall, an address
  # (a network appliance), Internet, VirtualNetworkGateway or None.
  routes = {
    for key, lz in local.landingzones : key => {
      for name, subnet in lz.subnets : name => merge(
        try(local.hub[key].firewall_private_ip, null) == null ? {} : {
          default = {
            name                   = "default"
            address_prefix         = "0.0.0.0/0"
            next_hop_type          = "VirtualAppliance"
            next_hop_in_ip_address = local.hub[key].firewall_private_ip
          }
        },
        {
          for route_name, route in subnet.routes : route_name => {
            name           = route_name
            address_prefix = route.address_prefix
            next_hop_type = (
              lower(route.next_hop) == "firewall" || can(cidrhost("${route.next_hop}/32", 0)) ? "VirtualAppliance" :
              lookup({ internet = "Internet", virtualnetworkgateway = "VirtualNetworkGateway" }, lower(route.next_hop), "None")
            )
            next_hop_in_ip_address = (
              lower(route.next_hop) == "firewall" ? try(local.hub[key].firewall_private_ip, null) :
              can(cidrhost("${route.next_hop}/32", 0)) ? route.next_hop : null
            )
          }
        },
      )
    }
  }
}

module "landingzone" {
  source   = "Azure/avm-ptn-alz-sub-vending/azure"
  version  = "0.4.1"
  for_each = local.landingzones

  location         = each.value.region
  enable_telemetry = false

  # The customer's subscription, placed and prepared. Its tags and name are set below, not here: the module only tags
  # a subscription it also renames.
  subscription_alias_enabled                        = false
  subscription_id                                   = each.value.subscription_id
  subscription_management_group_association_enabled = true
  subscription_management_group_id                  = each.value.decommission ? local.management_group.decommissioned : local.management_group[each.value.archetype]
  subscription_register_resource_providers_enabled  = true

  resource_group_creation_enabled = local.has_network[each.key]
  resource_groups = local.has_network[each.key] ? {
    network = { name = local.network_names[each.key].resource_group_name, location = each.value.region, tags = local.tags[each.key] }
  } : {}

  network_security_group_enabled = local.has_network[each.key]
  network_security_groups = local.has_network[each.key] ? {
    for name, subnet in each.value.subnets : name => {
      name               = local.network_names[each.key].subnets[name].network_security_group_name
      location           = each.value.region
      resource_group_key = "network"
      tags               = local.tags[each.key]
    }
  } : {}

  route_table_enabled = local.has_network[each.key] && each.value.connected
  route_tables = local.has_network[each.key] && each.value.connected ? {
    for name, subnet in each.value.subnets : name => {
      name                          = local.network_names[each.key].subnets[name].route_table_name
      location                      = each.value.region
      resource_group_key            = "network"
      bgp_route_propagation_enabled = false
      tags                          = local.tags[each.key]
      routes                        = local.routes[each.key][name]
    }
  } : {}

  virtual_network_enabled = local.has_network[each.key]
  virtual_networks = local.has_network[each.key] ? {
    spoke = {
      name               = local.network_names[each.key].virtual_network_name
      address_space      = [each.value.address_space]
      resource_group_key = "network"
      location           = each.value.region
      dns_servers        = try(local.hub[each.key].dns_servers, [])
      tags               = local.tags[each.key]

      subnets = {
        for name, subnet in each.value.subnets : name => {
          name                   = local.network_names[each.key].subnets[name].name
          address_prefix         = subnet.address_prefix
          network_security_group = { key_reference = name }
          route_table            = each.value.connected ? { key_reference = name } : null
        }
      }

      # Both ways. The spoke uses the hub's VPN or ExpressRoute gateway only when the hub has one.
      hub_peering_enabled      = each.value.connected
      hub_network_resource_id  = try(local.hub[each.key].id, null)
      hub_peering_name_tohub   = "peer-${each.value.name_suffix}-hub"
      hub_peering_name_fromhub = "peer-hub-${each.value.name_suffix}"
      hub_peering_options_tohub = {
        use_remote_gateways = try(local.hub[each.key].has_gateway, false)
      }
      hub_peering_options_fromhub = {
        allow_gateway_transit = try(local.hub[each.key].has_gateway, false)
      }
    }
  } : {}
}

# The subscription's tags, merged into the ones it has: tags the customer set stay.
resource "azapi_update_resource" "subscription_tags" {
  for_each = local.landingzones

  type        = "Microsoft.Resources/tags@2022-09-01"
  resource_id = "/subscriptions/${each.value.subscription_id}/providers/Microsoft.Resources/tags/default"
  body = {
    properties = { tags = local.tags[each.key] }
  }

  depends_on = [module.landingzone]
}

# The subscription's display name: lz-<workload>-<env>, so it reads as a landing zone. Off with rename_subscription: false.
resource "azapi_resource_action" "subscription_rename" {
  for_each = { for key, lz in local.landingzones : key => lz if lz.rename_subscription }

  type        = "Microsoft.Resources/subscriptions@2021-10-01"
  resource_id = "/subscriptions/${each.value.subscription_id}"
  action      = "providers/Microsoft.Subscription/rename"
  method      = "POST"
  body        = { subscriptionName = "lz-${each.key}" }

  depends_on = [module.landingzone]
}
