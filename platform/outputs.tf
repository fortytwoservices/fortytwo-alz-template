# What platform built, for people. Vending finds what it needs with data sources, by name.

output "management_groups" {
  description = "The management groups, by ID."
  value       = module.alz.management_group_resource_ids
}

output "workspace" {
  description = "The central Log Analytics workspace."
  value       = module.management.resource_id
}

output "hubs" {
  description = "Each hub, by region: its network, the firewall's private address, and the DNS servers its spokes use."
  value = {
    for region, hub in module.connectivity.connectivity.regions : region => {
      network     = hub.hub_virtual_network_id
      firewall    = hub.firewall_private_ip
      dns_servers = hub.dns_servers
    }
  }
}
