# Each landing zone's Entra groups (rbac_entra_groups): one for each role listed, grp-<prefix>-<workload>-<env>-<role>,
# with that role on its subscription (rights.tf). Owned by vending, which may change only the groups it owns
# (Group.Create), and by the landing zone's owner. A decommissioned landing zone loses them.

# vending-apply, which makes the groups and must own them to change them later (Group.Create). Named here, not taken
# from the provider: the plan runs as vending-plan, and the apply applies that plan as it is.
data "azapi_resource" "vending_apply" {
  type      = "Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31"
  name      = "id-${local.prefix}-vending-apply"
  parent_id = "${local.management}/resourceGroups/${try(local.customer.launchpad.resource_group, "rg-${local.prefix}-launchpad")}"

  response_export_values = ["properties.principalId"]
}

locals {
  # Every user named: owners, and members given by UPN. Found by UPN, or for a guest by mail.
  upns = sort(distinct(flatten([
    for key, lz in local.landingzones : concat(
      lz.owner != "" ? [lower(lz.owner)] : [],
      [for members in values(lz.rbac_entra_groups) : [for member in members : lower(member) if strcontains(member, "@")]],
    ) if !lz.decommission
  ])))

  user_ids = merge(
    { for user in try(data.azuread_users.by_mail[0].users, []) : lower(user.mail) => user.object_id if user.mail != "" },
    { for user in try(data.azuread_users.by_upn[0].users, []) : lower(user.user_principal_name) => user.object_id },
  )

  # A member's object ID: a user's, found above, or the one given.
  # distinct: the same member may be in more than one landing zone or role.
  member_ids = { for member in distinct(flatten([for lz in local.landingzones : [for members in values(lz.rbac_entra_groups) : members]])) : member => try(local.user_ids[lower(member)], member) }

  groups = merge([
    for key, lz in local.landingzones : {
      for role, members in lz.rbac_entra_groups : "${key}/${role}" => {
        landingzone = key
        role        = role
        members     = [for member in members : local.member_ids[member]]
      }
    } if !lz.decommission
  ]...)
}

data "azuread_users" "by_upn" {
  count = length(local.upns) > 0 ? 1 : 0

  user_principal_names = local.upns
  ignore_missing       = true
}

data "azuread_users" "by_mail" {
  count = length(local.upns) > 0 ? 1 : 0

  mails          = local.upns
  ignore_missing = true
}

resource "azuread_group" "landingzone" {
  for_each = local.groups

  display_name     = "grp-${local.prefix}-${each.value.landingzone}-${each.value.role}"
  description      = "Fortytwo ALZ: ${title(each.value.role)} on the landing zone ${each.value.landingzone}. Managed by vending: change it in landingzones/."
  security_enabled = true
  # No prevent_duplicate_names: it lists every group in the tenant, which needs Group.Read.All. vending-apply has only
  # Group.Create, so it may read and change only the groups it owns. The names are vending's own, one per landing zone
  # and role.

  owners = distinct(compact([
    data.azapi_resource.vending_apply.output.properties.principalId,
    try(local.user_ids[lower(local.landingzones[each.value.landingzone].owner)], ""),
  ]))
  members = each.value.members

  depends_on = [terraform_data.landingzone_checks]
}
