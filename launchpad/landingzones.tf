# The landing zones' resource group, in the management subscription. Vending makes each landing zone's state account
# and its plan and apply identities here, out of the landing zone's own subscription: there, its Owners could change
# the identities' federated credentials, and so get round the lock to the platform's workflows.
resource "azapi_resource" "landingzones" {
  type      = "Microsoft.Resources/resourceGroups@2024-11-01"
  name      = local.landingzones_resource_group
  parent_id = local.management
  location  = local.launchpad.location
  tags      = local.tags

  # Every landing zone's state is in it.
  lifecycle {
    prevent_destroy = true
  }
}
