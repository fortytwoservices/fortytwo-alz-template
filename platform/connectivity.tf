# Connectivity: a hub network in each region, with an optional firewall and DNS resolver (az-tf-mlz-connectivity-hub).
# The private DNS zones are in dns.tf, the platform's firewall rules in firewall.tf.

locals {
  # Each hub as the module takes it. Its subnets have a fixed layout in the hub's address space (a /22), so a part
  # turned on later never moves another:
  #   first /26           AzureFirewallSubnet
  #   second /26          AzureFirewallManagementSubnet (a Basic firewall's management NIC)
  #   next /27            GatewaySubnet (kept for a VPN or ExpressRoute gateway)
  #   second /24, /26     AzureBastionSubnet (kept for Bastion)
  #   then two /28s       the DNS resolver's inbound and outbound endpoints
  hub_virtual_networks = {
    for region, hub in var.hubs : region => {
      location            = region
      is_primary          = region == local.region
      address_space       = [hub.address_space]
      routing_supernet    = hub.routing_supernet
      name                = "vnet-hub-${local.name_suffix[region]}"
      resource_group_name = "rg-connectivity-${local.name_suffix[region]}"

      firewall = hub.firewall == null ? null : {
        name                             = "afw-hub-${local.name_suffix[region]}"
        sku_tier                         = hub.firewall.sku_tier
        subnet_address_prefix            = cidrsubnet(hub.address_space, 4, 0)
        management_subnet_address_prefix = hub.firewall.sku_tier == "Basic" ? cidrsubnet(hub.address_space, 4, 1) : null
        public_ip_name                   = "pip-afw-hub-${local.name_suffix[region]}"
        management_public_ip_name        = hub.firewall.sku_tier == "Basic" ? "pip-afwm-hub-${local.name_suffix[region]}" : null
        route_table_name                 = "rt-afw-hub-${local.name_suffix[region]}"
        firewall_policy = {
          name                     = "afwp-hub-${local.name_suffix[region]}"
          threat_intelligence_mode = hub.firewall.threat_intelligence_mode
        }
      }

      dns_resolver = hub.dns_resolver ? {
        name                           = "dnspr-hub-${local.name_suffix[region]}"
        inbound_subnet_address_prefix  = cidrsubnet(hub.address_space, 6, 20)
        inbound_endpoint_name          = "in-dnspr-hub-${local.name_suffix[region]}"
        outbound_subnet_address_prefix = cidrsubnet(hub.address_space, 6, 21)
        outbound_endpoint_name         = "out-dnspr-hub-${local.name_suffix[region]}"
      } : null
    }
  }
}

module "connectivity" {
  source = "git::https://github.com/fortytwoservices/az-tf-mlz-connectivity-hub.git?ref=v0.1.0"

  parent_id            = "/subscriptions/${local.subscriptions.connectivity}"
  hub_virtual_networks = local.hub_virtual_networks

  # The firewalls and resolvers send all their logs to the central workspace.
  diagnostic_settings = {
    workspace = {
      name                  = "diag-management-${local.name_suffix[local.region]}"
      workspace_resource_id = module.management.resource_id
      logs                  = [{ category_group = "allLogs" }]
    }
  }

  tags = local.tags
}

# The address ranges of each hub's landing zones (routing_supernet), as an IP group in the hub's resource group.
# Vending reads it to check that a landing zone's address space is inside its hub's ranges.
resource "azapi_resource" "landingzone_ranges" {
  for_each = var.hubs

  type      = "Microsoft.Network/ipGroups@2024-05-01"
  name      = "ipg-landingzones-${local.name_suffix[each.key]}"
  parent_id = "/subscriptions/${local.subscriptions.connectivity}/resourceGroups/rg-connectivity-${local.name_suffix[each.key]}"
  location  = each.key
  tags      = local.tags
  body = {
    properties = { ipAddresses = each.value.routing_supernet }
  }

  response_export_values = []

  depends_on = [module.connectivity]
}
