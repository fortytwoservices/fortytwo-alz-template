# The workload's resources: the same code for every environment. What differs between environments goes in
# tfvars/<env>/, as values of variables you declare in variables.tf.
#
# Example: a resource group, named like the platform's resources (naming.tf).
#
# resource "azapi_resource" "app_group" {
#   type      = "Microsoft.Resources/resourceGroups@2024-11-01"
#   name      = "rg-app-${local.name_suffix[local.region]}"
#   parent_id = "/subscriptions/${var.landingzone.subscription_id}"
#   location  = local.region
#   tags      = var.landingzone.tags
# }
#
# The landing zone's network (network.tf): local.network.subnets["private_endpoints"].id, .address_prefixes,
# local.network.virtual_network_id, .address_space, .dns_servers.
