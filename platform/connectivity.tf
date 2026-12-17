# Connectivity: a hub network in each region, with an optional firewall and DNS resolver (az-tf-mlz-connectivity-hub).
# The private DNS zones are in dns.tf, the platform's firewall rules in firewall.tf.

# The address space, from customer.yaml's network: one range for every network in Azure (network.address_space), and
# each region's part of it (network.regions; without it, primary_region has all of it). Each hub takes the first /22
# of its region's range; the rest is its landing zones'.

locals {
  network_address_space = try(tostring(local.customer.network.address_space), "")
  region_ranges = try(local.customer.network.regions, null) == null ? { (local.region) = local.network_address_space } : {
    for region, range in local.customer.network.regions : region => try(tostring(range), "")
  }

  # Each range as numbers: its prefix length, first address and size. One that isn't a range (or has host bits set,
  # like 10.42.0.5/16) has no entry.
  ranges = {
    for cidr in toset(concat([local.network_address_space], values(local.region_ranges))) : cidr => {
      bits  = tonumber(split("/", cidr)[1])
      first = sum([for i, octet in split(".", cidrhost(cidr, 0)) : tonumber(octet) * pow(256, 3 - i)])
      size  = pow(2, 32 - tonumber(split("/", cidr)[1]))
    }
    if can(regex("^[0-9]{1,3}(\\.[0-9]{1,3}){3}/[0-9]{1,2}$", cidr)) && try(cidrhost(cidr, 0) == split("/", cidr)[0], false)
  }

  hub_ranges = {
    for region in keys(var.hubs) : region => try(cidrsubnet(local.region_ranges[region], 22 - local.ranges[local.region_ranges[region]].bits, 0), null)
  }

  network_problems = compact(flatten([
    contains(keys(local.ranges), local.network_address_space) ? "" : (local.network_address_space == ""
      ? "network.address_space is required: one range for every network in Azure, such as 10.42.0.0/16"
    : "network.address_space ${local.network_address_space} is not an address range, such as 10.42.0.0/16"),
    contains(keys(var.hubs), local.region) ? "" : "platform.tfvars: hubs has none in primary_region, ${local.region}",
    [for region in keys(var.hubs) : contains(keys(local.region_ranges), region) ? "" : "network.regions has no range for ${region}, where hubs has a hub"],
    [for region, range in local.region_ranges : !contains(keys(local.ranges), range)
      ? [range == local.network_address_space ? "" : "network.regions.${region} ${range} is not an address range, such as 10.42.0.0/17"]
      : compact([
        local.ranges[range].bits <= 21 ? "" : "network.regions.${region} ${range} is smaller than a /21: its hub takes a /22, its landing zones the rest",
        try(
          local.ranges[range].first >= local.ranges[local.network_address_space].first &&
          local.ranges[range].first + local.ranges[range].size <= local.ranges[local.network_address_space].first + local.ranges[local.network_address_space].size,
        true) ? "" : "network.regions.${region} ${range} is outside network.address_space ${local.network_address_space}",
        join(", ", [
          for other, other_range in local.region_ranges : other if other != region && contains(keys(local.ranges), other_range) && (
            local.ranges[range].first < local.ranges[other_range].first + local.ranges[other_range].size &&
            local.ranges[other_range].first < local.ranges[range].first + local.ranges[range].size
          )
        ]) == "" ? "" : "network.regions.${region} ${range} overlaps another region's range",
      ])
    ],
  ]))
}

# Every problem with the address space, before anything is made.
resource "terraform_data" "network" {
  input = local.region_ranges

  lifecycle {
    precondition {
      condition     = length(local.network_problems) == 0
      error_message = "config/customer.yaml, network:\n- ${join("\n- ", local.network_problems)}"
    }
  }
}

locals {
  # Each hub as the module takes it. Its subnets have a fixed layout in the hub's address space (a /22), so a part
  # turned on later never moves another:
  #   first /26           AzureFirewallSubnet
  #   second /26          AzureFirewallManagementSubnet (a Basic firewall's management NIC)
  #   next /27            GatewaySubnet (kept for a VPN or ExpressRoute gateway)
  #   second /24, /26     AzureBastionSubnet (Bastion, hubs.bastion)
  #   then two /28s       the DNS resolver's inbound and outbound endpoints
  hub_virtual_networks = {
    for region, hub in var.hubs : region => {
      location            = region
      is_primary          = region == local.region
      address_space       = [local.hub_ranges[region]]
      routing_supernet    = [local.region_ranges[region]]
      name                = "vnet-hub-${local.name_suffix[region]}"
      resource_group_name = "rg-connectivity-${local.name_suffix[region]}"

      firewall = hub.firewall == null ? null : {
        name                             = "afw-hub-${local.name_suffix[region]}"
        sku_tier                         = hub.firewall.sku_tier
        subnet_address_prefix            = cidrsubnet(local.hub_ranges[region], 4, 0)
        management_subnet_address_prefix = hub.firewall.sku_tier == "Basic" ? cidrsubnet(local.hub_ranges[region], 4, 1) : null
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
        inbound_subnet_address_prefix  = cidrsubnet(local.hub_ranges[region], 6, 20)
        inbound_endpoint_name          = "in-dnspr-hub-${local.name_suffix[region]}"
        outbound_subnet_address_prefix = cidrsubnet(local.hub_ranges[region], 6, 21)
        outbound_endpoint_name         = "out-dnspr-hub-${local.name_suffix[region]}"
      } : null

      # In the /26 the layout keeps for it. The module makes the subnet and the public address.
      bastion = hub.bastion == null ? null : {
        name                   = "bas-hub-${local.name_suffix[region]}"
        subnet_address_prefix  = cidrsubnet(local.hub_ranges[region], 4, 4)
        public_ip_name         = "pip-bas-hub-${local.name_suffix[region]}"
        sku                    = hub.bastion.sku
        zones                  = hub.bastion.zones
        scale_units            = hub.bastion.scale_units
        copy_paste_enabled     = hub.bastion.copy_paste_enabled
        file_copy_enabled      = hub.bastion.file_copy_enabled
        ip_connect_enabled     = hub.bastion.ip_connect_enabled
        kerberos_enabled       = hub.bastion.kerberos_enabled
        shareable_link_enabled = hub.bastion.shareable_link_enabled
        tunneling_enabled      = hub.bastion.tunneling_enabled
      }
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

# Each hub's region's range (customer.yaml's network), as an IP group in the hub's resource group. Vending reads it to
# check that a landing zone's address space is inside it.
resource "azapi_resource" "landingzone_ranges" {
  for_each = var.hubs

  type      = "Microsoft.Network/ipGroups@2024-05-01"
  name      = "ipg-landingzones-${local.name_suffix[each.key]}"
  parent_id = "/subscriptions/${local.subscriptions.connectivity}/resourceGroups/rg-connectivity-${local.name_suffix[each.key]}"
  location  = each.key
  tags      = local.tags
  body = {
    properties = { ipAddresses = [local.region_ranges[each.key]] }
  }

  response_export_values = []

  depends_on = [module.connectivity]
}

# Who may connect through each hub's Bastion: Reader on the bastion host, besides their rights on the machine.
resource "azapi_resource" "bastion_reader" {
  for_each = merge([
    for region, hub in var.hubs : { for group in try(hub.bastion.reader_group_ids, []) : "${region}/${group}" => { region = region, group = group } }
    if hub.bastion != null
  ]...)

  type = "Microsoft.Authorization/roleAssignments@2022-04-01"
  name = uuidv5("url", "fortytwo-alz/${local.top_id}/bastion-reader/${each.key}")
  # The bastion host's ID, from its name: known when planning.
  parent_id = "/subscriptions/${local.subscriptions.connectivity}/resourceGroups/rg-connectivity-${local.name_suffix[each.value.region]}/providers/Microsoft.Network/bastionHosts/bas-hub-${local.name_suffix[each.value.region]}"
  body = {
    properties = {
      roleDefinitionId = "/subscriptions/${local.subscriptions.connectivity}/providers/Microsoft.Authorization/roleDefinitions/acdd72a7-3385-48ef-bd42-f606fba81ae7" # Reader
      principalId      = each.value.group
      principalType    = "Group"
      description      = "Platform: connects through the hub's Bastion (tfvars: hubs.${each.value.region}.bastion.reader_group_ids)."
    }
  }

  response_export_values = []

  depends_on = [module.connectivity]
}
