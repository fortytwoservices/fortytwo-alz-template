# The landing zones' rights, on their own subscription and state account:
# - plan identity: Reader; Storage Blob Data Reader on the state;
# - apply identity: Contributor, and Role Based Access Control Administrator that may not give or take away Owner,
#   User Access Administrator or itself; Storage Blob Data Contributor on the state;
# - each Entra group: the role it is named for (owner, contributor, reader).
# vending-apply may give them: it owns the landing zone groups (platform/governance.tf), and on the state group it may
# give only the two blob data roles (launchpad/roles.tf).

locals {
  role = {
    owner                    = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635"
    contributor              = "b24988ac-6180-42a0-ab88-20f7382dd24c"
    reader                   = "acdd72a7-3385-48ef-bd42-f606fba81ae7"
    user_access_admin        = "18d7d88d-d35e-4fb5-a5c3-7773c20a72d9"
    rbac_administrator       = "f58310d9-a9f6-439a-9e8d-f62e7b41a168"
    storage_blob_contributor = "ba92f5b4-2d11-453d-a403-e96b0029c9fe"
    storage_blob_reader      = "2a2b9908-6ea1-4ae2-8e65-a410df84e7d1"
  }

  # The apply identity's Role Based Access Control Administrator: any role but these three.
  privileged = "${local.role.owner}, ${local.role.user_access_admin}, ${local.role.rbac_administrator}"
  not_privileged = join(" ", [
    "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR",
    "(@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAllValues:GuidNotEquals {${local.privileged}}))",
    "AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR",
    "(@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAllValues:GuidNotEquals {${local.privileged}}))",
  ])

  role_assignments = merge(
    merge([
      for key, lz in local.landingzones : {
        "${key}/plan/subscription"  = { principal = azapi_resource.identity["${key}/plan"].output.properties.principalId, type = "ServicePrincipal", role = local.role.reader, scope = "/subscriptions/${lz.subscription_id}", condition = null }
        "${key}/plan/state"         = { principal = azapi_resource.identity["${key}/plan"].output.properties.principalId, type = "ServicePrincipal", role = local.role.storage_blob_reader, scope = azapi_resource.state_container[key].id, condition = null }
        "${key}/apply/subscription" = { principal = azapi_resource.identity["${key}/apply"].output.properties.principalId, type = "ServicePrincipal", role = local.role.contributor, scope = "/subscriptions/${lz.subscription_id}", condition = null }
        "${key}/apply/rbac"         = { principal = azapi_resource.identity["${key}/apply"].output.properties.principalId, type = "ServicePrincipal", role = local.role.rbac_administrator, scope = "/subscriptions/${lz.subscription_id}", condition = local.not_privileged }
        "${key}/apply/state"        = { principal = azapi_resource.identity["${key}/apply"].output.properties.principalId, type = "ServicePrincipal", role = local.role.storage_blob_contributor, scope = azapi_resource.state_container[key].id, condition = null }
      } if !lz.decommission
    ]...),
    {
      for key, group in local.groups : "${key}/group" => {
        principal = azuread_group.landingzone[key].object_id
        type      = "Group"
        role      = local.role[group.role]
        scope     = "/subscriptions/${local.landingzones[group.landingzone].subscription_id}"
        condition = null
      }
    },
  )
}

resource "azapi_resource" "role_assignment" {
  for_each = local.role_assignments

  type = "Microsoft.Authorization/roleAssignments@2022-04-01"
  # A new principal gives a new assignment: an assignment can't change its principal.
  name      = uuidv5("url", "fortytwo-alz/vending/${each.key}/${each.value.principal}")
  parent_id = each.value.scope
  body = {
    properties = merge(
      {
        principalId   = each.value.principal
        principalType = each.value.type
        # In the form Azure stores: inside the subscription of the scope.
        roleDefinitionId = "${join("/", slice(split("/", each.value.scope), 0, 3))}/providers/Microsoft.Authorization/roleDefinitions/${each.value.role}"
        description      = "Fortytwo ALZ vending: ${each.key}."
      },
      { for k, v in { condition = each.value.condition, conditionVersion = "2.0" } : k => v if each.value.condition != null },
    )
  }
}
