# The landing zones' two resource groups, in the management subscription. Vending makes each landing zone's plan and
# apply identities in one, and its state account in the other. Both are out of the landing zone's own subscription:
# there, its Owners could change the identities' federated credentials, and so get round the lock to the platform's
# workflows. Two groups, because they live differently: a landing zone's identities go when it is decommissioned, its
# state account stays.
resource "azapi_resource" "landingzone_identities" {
  type      = "Microsoft.Resources/resourceGroups@2024-11-01"
  name      = local.landingzone_identities_resource_group
  parent_id = local.management
  location  = local.launchpad.location
  tags      = local.tags
}

resource "azapi_resource" "landingzone_state" {
  type      = "Microsoft.Resources/resourceGroups@2024-11-01"
  name      = local.landingzone_state_resource_group
  parent_id = local.management
  location  = local.launchpad.location
  tags      = local.tags

  # Every landing zone's state is in it.
  lifecycle {
    prevent_destroy = true
  }
}

# v0.8.0 made one group for both, rg-<prefix>-landingzones. Launchpad forgets it without deleting it: if it is empty,
# delete it by hand.
removed {
  from = azapi_resource.landingzones

  lifecycle {
    destroy = false
  }
}
