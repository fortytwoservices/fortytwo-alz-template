# The workload's resources: the same code for every environment. What differs between environments goes in
# tfvars/<env>/, as values of variables you declare in variables.tf.
#
# Example: a resource group named from the customer's template.
#
# module "app_group_name" {
#   source  = "git::https://github.com/fortytwoservices/az-tf-mlz-naming.git?ref=v0.1.0"
#   naming  = var.landingzone.naming
#   type    = "resource_group"
#   purpose = "app"
# }
#
# resource "azapi_resource" "app_group" {
#   type      = "Microsoft.Resources/resourceGroups@2024-11-01"
#   name      = module.app_group_name.name
#   parent_id = "/subscriptions/${var.landingzone.subscription_id}"
#   location  = var.landingzone.region
#   tags      = var.landingzone.tags
# }
#
# The landing zone's network, by ID: var.landingzone.network.subnets["workload"].id,
# .subnets["private_endpoints"].id, .virtual_network_id, .address_space.
