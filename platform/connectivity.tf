# Connectivity: a hub network in each region, with an optional firewall and DNS resolver (az-tf-mlz-connectivity-hub).
# The private DNS zones are in dns.tf, the platform's firewall rules in firewall.tf, the management and identity
# networks in networks.tf.

# The address space, from customer.yaml's network: one range for every network in Azure (network.address_space), and
# each region's part of it (network.regions; without it, primary_region has all of it). A region is a range (the
# short form), or the long form:
#   range:        its landing zones' part. Default, with one region only: network.address_space
#   connectivity: its hub's range, a /24 or larger. Default: the first /22 of range
#   management:   the management network's range. Default: none, and no management network
#   identity:     the identity network's range. Default: none, and no identity network
# The hub, management and identity ranges may be inside the region's range (its landing zones then keep out of them)
# or elsewhere in network.address_space.

locals {
  network_address_space = try(tostring(local.customer.network.address_space), "")
  network_regions       = try(local.customer.network.regions, null)
  network_region_count  = try(length(keys(local.network_regions)), 0)
  network_roles         = ["connectivity", "management", "identity"]

  # Each region's settings, from either form; without network.regions, primary_region with all of the address space.
  region_settings = merge(
    {
      for region in [local.region] : region => {
        keys  = []
        range = local.network_address_space
        roles = { for role in local.network_roles : role => null }
      } if local.network_region_count == 0
    },
    {
      for region in try(keys(local.network_regions), []) : region => {
        keys = try(keys(local.network_regions[region]), [])
        range = try(tostring(local.network_regions[region]), null) != null ? tostring(local.network_regions[region]) : try(
        tostring(local.network_regions[region].range), local.network_region_count == 1 ? local.network_address_space : "")
        # connectivity, management and identity: null when not given.
        roles = { for role in local.network_roles : role => try(tostring(local.network_regions[region][role]), null) }
      }
    },
  )
  region_ranges = { for region, settings in local.region_settings : region => settings.range }

  # Each hub's range: given, or the first /22 of its region's range.
  hub_ranges = {
    for region in keys(var.hubs) : region => try(coalesce(
      local.region_settings[region].roles.connectivity,
      cidrsubnet(local.region_ranges[region], 22 - tonumber(split("/", local.region_ranges[region])[1]), 0),
    ), null)
  }

  # The management and identity networks: one for each range given, by region and role.
  platform_networks = merge([
    for region, settings in local.region_settings : {
      for role in ["management", "identity"] : "${region}/${role}" => {
        region = region
        role   = role
        range  = settings.roles[role]
      } if settings.roles[role] != null
    }
  ]...)

  # Every range the platform's own networks take: the hubs, management and identity.
  platform_ranges = merge(
    { for region, range in local.hub_ranges : "${region}/connectivity" => { region = region, range = range } if range != null },
    { for key, network in local.platform_networks : key => { region = network.region, range = network.range } },
  )

  # Each range as numbers: its prefix length, first address and size. One that isn't a range (or has host bits set,
  # like 10.42.0.5/16) has no entry.
  ranges = {
    for cidr in toset(compact(concat(
      [local.network_address_space],
      values(local.region_ranges),
      flatten([for settings in values(local.region_settings) : values(settings.roles)]),
      [for range in values(local.hub_ranges) : range if range != null],
      ))) : cidr => {
      bits  = tonumber(split("/", cidr)[1])
      first = sum([for i, octet in split(".", cidrhost(cidr, 0)) : tonumber(octet) * pow(256, 3 - i)])
      size  = pow(2, 32 - tonumber(split("/", cidr)[1]))
    }
    if can(regex("^[0-9]{1,3}(\\.[0-9]{1,3}){3}/[0-9]{1,2}$", cidr)) && try(cidrhost(cidr, 0) == split("/", cidr)[0], false)
  }
  # Whether a range is inside network.address_space, and whether two ranges overlap.
  in_address_space = {
    for cidr, range in local.ranges : cidr => try(
      range.first >= local.ranges[local.network_address_space].first &&
      range.first + range.size <= local.ranges[local.network_address_space].first + local.ranges[local.network_address_space].size,
    true)
  }

  network_problems = compact(flatten([
    contains(keys(local.ranges), local.network_address_space) ? "" : (local.network_address_space == ""
      ? "network.address_space is required: one range for every network in Azure, such as 10.42.0.0/16"
    : "network.address_space ${local.network_address_space} is not an address range, such as 10.42.0.0/16"),
    contains(keys(var.hubs), local.region) ? "" : "platform.tfvars: hubs has none in primary_region, ${local.region}",
    [for region in keys(var.hubs) : contains(keys(local.region_ranges), region) ? "" : "network.regions has no range for ${region}, where hubs has a hub"],
    [for region, settings in local.region_settings : join(", ", setsubtract(settings.keys, concat(["range"], local.network_roles))) == "" ? "" :
    "network.regions.${region} takes range, connectivity, management and identity, not ${join(", ", setsubtract(settings.keys, concat(["range"], local.network_roles)))}"],
    [for region, range in local.region_ranges : !contains(keys(local.ranges), range)
      ? [range == "" ? "network.regions.${region} needs a range, its landing zones' part of network.address_space" :
      range == local.network_address_space ? "" : "network.regions.${region} ${range} is not an address range, such as 10.42.0.0/17"]
      : compact([
        local.region_settings[region].roles.connectivity != null || !contains(keys(var.hubs), region) || local.ranges[range].bits <= 21 ? "" :
        "network.regions.${region} ${range} is smaller than a /21: its hub takes its first /22 and its landing zones the rest. Give the hub a range of its own (connectivity), or a larger range",
        local.in_address_space[range] ? "" : "network.regions.${region} ${range} is outside network.address_space ${local.network_address_space}",
        join(", ", [
          for other, other_range in local.region_ranges : other if other != region && contains(keys(local.ranges), other_range) && (
            local.ranges[range].first < local.ranges[other_range].first + local.ranges[other_range].size &&
            local.ranges[other_range].first < local.ranges[range].first + local.ranges[range].size
          )
        ]) == "" ? "" : "network.regions.${region} ${range} overlaps another region's range",
      ])
    ],
    # The hub, management and identity ranges given.
    [for region, settings in local.region_settings : [for role, range in settings.roles : range == null ? "" : (
      !contains(keys(local.ranges), range) ? "network.regions.${region}.${role} ${range} is not an address range, such as 10.42.4.0/24" :
      role == "connectivity" && local.ranges[range].bits > 24 ? "network.regions.${region}.connectivity ${range} is smaller than a /24, the least a hub takes" :
      local.ranges[range].bits > 29 ? "network.regions.${region}.${role} ${range} is smaller than a /29, the least a network takes" :
      !local.in_address_space[range] ? "network.regions.${region}.${role} ${range} is outside network.address_space ${local.network_address_space}" :
      !contains(keys(var.hubs), region) ? "network.regions.${region}.${role}: there is no hub in ${region} (platform.tfvars: hubs)" :
      role == "identity" && !contains(keys(local.subscriptions), "identity") ? "network.regions.${region}.identity needs subscriptions.identity: the identity network goes in that subscription" : ""
    )]],
    # No two of the platform's networks overlap, and none overlaps another region's landing zones.
    [for key, network in local.platform_ranges : contains(keys(local.ranges), network.range) ? compact([
      join(", ", [
        for other_key, other in local.platform_ranges : other_key if other_key != key && contains(keys(local.ranges), other.range) && (
          local.ranges[network.range].first < local.ranges[other.range].first + local.ranges[other.range].size &&
          local.ranges[other.range].first < local.ranges[network.range].first + local.ranges[network.range].size
        )
      ]) == "" ? "" : "network.regions.${replace(key, "/", ".")} ${network.range} overlaps another of the platform's networks",
      join(", ", [
        for region, range in local.region_ranges : region if region != network.region && contains(keys(local.ranges), range) && (
          local.ranges[network.range].first < local.ranges[range].first + local.ranges[range].size &&
          local.ranges[range].first < local.ranges[network.range].first + local.ranges[network.range].size
        )
      ]) == "" ? "" : "network.regions.${replace(key, "/", ".")} ${network.range} overlaps another region's range",
    ]) : []],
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
  # The ranges the hub module is given. While network_problems lists anything (and the plan stops on it), a stand-in,
  # so that the module isn't given a range it can't use and the problems are what the plan shows.
  network_ok        = length(local.network_problems) == 0
  hub_layout_ranges = { for region in keys(var.hubs) : region => local.network_ok ? local.hub_ranges[region] : "10.255.252.0/22" }

  # Each hub's subnets, in a fixed layout of its range, so a part turned on later never moves another.
  # A /23 or larger:
  #   first /26           AzureFirewallSubnet
  #   second /26          AzureFirewallManagementSubnet (a Basic firewall's management NIC)
  #   next /27            GatewaySubnet (kept for a VPN or ExpressRoute gateway)
  #   second /24, /26     AzureBastionSubnet (Bastion, hubs.bastion)
  #   then two /28s       the DNS resolver's inbound and outbound endpoints
  # A /24, packed: the same first three, then the resolver's two /28s (.160, .176) and Bastion's /26 (.192).
  hub_subnets = {
    for region, range in local.hub_layout_ranges : region => tonumber(split("/", range)[1]) == 24 ? {
      firewall            = cidrsubnet(range, 2, 0)
      firewall_management = cidrsubnet(range, 2, 1)
      gateway             = cidrsubnet(range, 3, 4)
      dns_inbound         = cidrsubnet(range, 4, 10)
      dns_outbound        = cidrsubnet(range, 4, 11)
      bastion             = cidrsubnet(range, 2, 3)
      } : {
      firewall            = cidrsubnet(range, 26 - tonumber(split("/", range)[1]), 0)
      firewall_management = cidrsubnet(range, 26 - tonumber(split("/", range)[1]), 1)
      gateway             = cidrsubnet(range, 27 - tonumber(split("/", range)[1]), 4)
      bastion             = cidrsubnet(range, 26 - tonumber(split("/", range)[1]), 4)
      dns_inbound         = cidrsubnet(range, 28 - tonumber(split("/", range)[1]), 20)
      dns_outbound        = cidrsubnet(range, 28 - tonumber(split("/", range)[1]), 21)
    }
  }

  # Each region's management and identity ranges that are outside its range: other hubs route them to its firewall
  # with the region's range (routing_supernet), and the platform's firewall rules take them as a source.
  region_platform_ranges = {
    for region in keys(var.hubs) : region => [
      for network in values(local.platform_networks) : network.range if network.region == region && local.network_ok
    ]
  }
  # The hub's range, when connectivity puts it outside the region's: its subnets of the customer's (networks.tf) are a
  # source for the platform's firewall rules too.
  hub_ranges_outside = {
    for region in keys(var.hubs) : region => [
      for range in compact([local.network_ok ? local.hub_ranges[region] : ""]) : range if !try(
        local.ranges[range].first >= local.ranges[local.region_ranges[region]].first &&
        local.ranges[range].first + local.ranges[range].size <= local.ranges[local.region_ranges[region]].first + local.ranges[local.region_ranges[region]].size,
      false)
    ]
  }
  region_platform_ranges_outside = {
    for region, list in local.region_platform_ranges : region => [
      for range in list : range if !try(
        local.ranges[range].first >= local.ranges[local.region_ranges[region]].first &&
        local.ranges[range].first + local.ranges[range].size <= local.ranges[local.region_ranges[region]].first + local.ranges[local.region_ranges[region]].size,
      false)
    ]
  }
  # The source of a platform firewall rule without from: the region's range, and its hub, management and identity
  # networks outside it.
  firewall_sources = {
    for region in keys(var.hubs) : region => local.network_ok ? concat([local.region_ranges[region]], local.hub_ranges_outside[region], local.region_platform_ranges_outside[region]) : ["10.255.252.0/22"]
  }

  # Each hub as the module takes it.
  hub_virtual_networks = {
    for region, hub in var.hubs : region => {
      location            = region
      is_primary          = region == local.region
      address_space       = [local.hub_layout_ranges[region]]
      routing_supernet    = local.network_ok ? concat([local.region_ranges[region]], local.region_platform_ranges_outside[region]) : ["10.255.252.0/22"]
      name                = "vnet-hub-${local.name_suffix[region]}"
      resource_group_name = "rg-connectivity-${local.name_suffix[region]}"

      firewall = hub.firewall == null ? null : {
        name                             = "afw-hub-${local.name_suffix[region]}"
        sku_tier                         = hub.firewall.sku_tier
        subnet_address_prefix            = local.hub_subnets[region].firewall
        management_subnet_address_prefix = hub.firewall.sku_tier == "Basic" ? local.hub_subnets[region].firewall_management : null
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
        inbound_subnet_address_prefix  = local.hub_subnets[region].dns_inbound
        inbound_endpoint_name          = "in-dnspr-hub-${local.name_suffix[region]}"
        outbound_subnet_address_prefix = local.hub_subnets[region].dns_outbound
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
