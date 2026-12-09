# The rights of the platform and vending identities (docs/launchpad-setup.md, "Roles that launchpad grants").
# Launchpad's own rights were granted by launchpad/prepare.sh and stay outside launchpad's code: it never changes its
# own.
#
# Vending's rights on the landing zone management groups and on <top>-unused-subscriptions come from platform, which
# creates those groups.

locals {
  # Built-in roles by ID. Azure stores a role's ID in the form of the assignment's scope: the subscription's own form
  # inside a subscription, the bare form on a management group. role_definition_id below writes it that way, so plans
  # stay clean.
  builtin = {
    owner                    = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635"
    reader                   = "acdd72a7-3385-48ef-bd42-f606fba81ae7"
    storage_blob_contributor = "ba92f5b4-2d11-453d-a403-e96b0029c9fe"
    storage_blob_reader      = "2a2b9908-6ea1-4ae2-8e65-a410df84e7d1"
  }

  role_assignments = merge(
    {
      "platform-plan/top-group"   = { identity = "platform-plan", role = local.builtin.reader, scope = local.top_group }
      "platform-apply/top-group"  = { identity = "platform-apply", role = local.builtin.owner, scope = local.top_group }
      "vending-plan/top-group"    = { identity = "vending-plan", role = local.builtin.reader, scope = local.top_group }
      "vending-apply/top-group"   = { identity = "vending-apply", role = local.builtin.reader, scope = local.top_group }
      "vending-apply/hub-peering" = { identity = "vending-apply", role = azapi_resource.hub_peering.id, scope = local.connectivity }
      "platform-plan/state"       = { identity = "platform-plan", role = local.builtin.storage_blob_reader, scope = azapi_resource.container["platform"].id }
      "platform-apply/state"      = { identity = "platform-apply", role = local.builtin.storage_blob_contributor, scope = azapi_resource.container["platform"].id }
      "vending-plan/state"        = { identity = "vending-plan", role = local.builtin.storage_blob_reader, scope = azapi_resource.container["vending"].id }
      "vending-apply/state"       = { identity = "vending-apply", role = local.builtin.storage_blob_contributor, scope = azapi_resource.container["vending"].id }
    },
  )
}

# Vending peers each landing zone's network with its hub, from both sides, and may do nothing else in the
# connectivity subscription.
resource "azapi_resource" "hub_peering" {
  type      = "Microsoft.Authorization/roleDefinitions@2022-04-01"
  name      = uuidv5("url", "fortytwo-alz/${local.customer.top_management_group}/hub-peering")
  parent_id = local.connectivity
  body = {
    properties = {
      roleName    = "${local.prefix} hub peering"
      description = "Fortytwo ALZ vending: peer landing zone networks with the hubs."
      type        = "CustomRole"
      permissions = [{
        actions = [
          "Microsoft.Network/virtualNetworks/read",
          "Microsoft.Network/virtualNetworks/peer/action",
          "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/read",
          "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/write",
          "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/delete",
        ]
        notActions = []
      }]
      assignableScopes = [local.connectivity]
    }
  }
}

resource "azapi_resource" "role_assignment" {
  for_each = local.role_assignments

  type = "Microsoft.Authorization/roleAssignments@2022-04-01"
  # Azure cannot change an assignment's principal, so a new principal makes a new assignment.
  name      = uuidv5("url", "fortytwo-alz/${local.customer.top_management_group}/launchpad/${each.key}/${azapi_resource.identity[each.value.identity].output.properties.principalId}")
  parent_id = each.value.scope
  body = {
    properties = {
      roleDefinitionId = startswith(each.value.role, "/") ? each.value.role : (
        startswith(each.value.scope, "/subscriptions/")
        ? "${join("/", slice(split("/", each.value.scope), 0, 3))}/providers/Microsoft.Authorization/roleDefinitions/${each.value.role}"
        : "/providers/Microsoft.Authorization/roleDefinitions/${each.value.role}"
      )
      principalId   = azapi_resource.identity[each.value.identity].output.properties.principalId
      principalType = "ServicePrincipal"
      description   = "Fortytwo ALZ launchpad: ${each.key}"
    }
  }

  # A new identity takes a minute to reach every Entra ID replica. A real lack of rights still fails, after ten minutes.
  retry = { error_message_regex = ["PrincipalNotFound", "AuthorizationFailed"] }

  timeouts {
    create = "10m"
  }
}
