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
    contributor              = "b24988ac-6180-42a0-ab88-20f7382dd24c"
    reader                   = "acdd72a7-3385-48ef-bd42-f606fba81ae7"
    rbac_administrator       = "f58310d9-a9f6-439a-9e8d-f62e7b41a168"
    storage_blob_contributor = "ba92f5b4-2d11-453d-a403-e96b0029c9fe"
    storage_blob_reader      = "2a2b9908-6ea1-4ae2-8e65-a410df84e7d1"
  }

  # Role Based Access Control Administrator, limited to giving and taking away the two blob data roles: vending gives
  # each landing zone's identities their rights on its own state account, and nothing else.
  blob_roles_only = join(" ", [
    "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR",
    "(@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.builtin.storage_blob_contributor}, ${local.builtin.storage_blob_reader}}))",
    "AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR",
    "(@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.builtin.storage_blob_contributor}, ${local.builtin.storage_blob_reader}}))",
  ])

  role_assignments = { for key, assignment in local.role_assignment_list : key => merge({ condition = null }, assignment) }
  role_assignment_list = merge(
    {
      "platform-plan/top-group"           = { identity = "platform-plan", role = local.builtin.reader, scope = local.top_group }
      "platform-apply/top-group"          = { identity = "platform-apply", role = local.builtin.owner, scope = local.top_group }
      "vending-plan/top-group"            = { identity = "vending-plan", role = local.builtin.reader, scope = local.top_group }
      "vending-apply/top-group"           = { identity = "vending-apply", role = local.builtin.reader, scope = local.top_group }
      "vending-apply/landingzone-network" = { identity = "vending-apply", role = azapi_resource.landingzone_network.id, scope = local.connectivity }
      # The landing zones' identities and state accounts (landingzones.tf). Blob data: vending writes each landing
      # zone's first, empty state, which its plan identity can't.
      "vending-apply/landingzone-identities"       = { identity = "vending-apply", role = local.builtin.contributor, scope = azapi_resource.landingzone_identities.id }
      "vending-apply/landingzone-state"            = { identity = "vending-apply", role = local.builtin.contributor, scope = azapi_resource.landingzone_state.id }
      "vending-apply/landingzone-state-blob-roles" = { identity = "vending-apply", role = local.builtin.rbac_administrator, scope = azapi_resource.landingzone_state.id, condition = local.blob_roles_only }
      "vending-apply/landingzone-state-data"       = { identity = "vending-apply", role = local.builtin.storage_blob_contributor, scope = azapi_resource.landingzone_state.id }
      "platform-plan/state"                        = { identity = "platform-plan", role = local.builtin.storage_blob_reader, scope = azapi_resource.container["platform"].id }
      "platform-apply/state"                       = { identity = "platform-apply", role = local.builtin.storage_blob_contributor, scope = azapi_resource.container["platform"].id }
      "vending-plan/state"                         = { identity = "vending-plan", role = local.builtin.storage_blob_reader, scope = azapi_resource.container["vending"].id }
      "vending-apply/state"                        = { identity = "vending-apply", role = local.builtin.storage_blob_contributor, scope = azapi_resource.container["vending"].id }
    },
    # The landing zones' state accounts' private endpoints (private-endpoints.tf): in the subnet, names in the zone.
    local.private_endpoints ? {
      "vending-apply/private-endpoint-subnet" = { identity = "vending-apply", role = azapi_resource.private_endpoints_role[0].name, scope = local.private_endpoint_subnet_id }
      "vending-apply/private-dns-zone"        = { identity = "vending-apply", role = azapi_resource.private_endpoints_role[0].name, scope = local.private_dns_zone_id }
    } : {},
  )
}

# Vending peers each landing zone's network with its hub, from both sides, and writes the landing zones' rule
# collection group in each hub's firewall policy. It may do nothing else in the connectivity subscription.
moved {
  from = azapi_resource.hub_peering
  to   = azapi_resource.landingzone_network
}

# The key changes the assignment's name, so it is made again: destroyed first, then created.
moved {
  from = azapi_resource.role_assignment["vending-apply/hub-peering"]
  to   = azapi_resource.role_assignment["vending-apply/landingzone-network"]
}

# The name keeps its first seed (hub-peering): a role definition's ID can't change while it is assigned.
resource "azapi_resource" "landingzone_network" {
  type      = "Microsoft.Authorization/roleDefinitions@2022-04-01"
  name      = uuidv5("url", "fortytwo-alz/${local.top_id}/hub-peering")
  parent_id = local.connectivity
  body = {
    properties = {
      roleName    = "${local.prefix} landing zone network"
      description = "Fortytwo ALZ vending: peer landing zone networks with the hubs, and write their firewall rules."
      type        = "CustomRole"
      permissions = [{
        actions = [
          "Microsoft.Network/virtualNetworks/read",
          "Microsoft.Network/virtualNetworks/peer/action",
          "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/read",
          "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/write",
          "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/delete",
          "Microsoft.Network/firewallPolicies/read",
          "Microsoft.Network/firewallPolicies/ruleCollectionGroups/read",
          "Microsoft.Network/firewallPolicies/ruleCollectionGroups/write",
          "Microsoft.Network/firewallPolicies/ruleCollectionGroups/delete",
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
  name      = uuidv5("url", "fortytwo-alz/${local.top_id}/launchpad/${each.key}/${azapi_resource.identity[each.value.identity].output.properties.principalId}")
  parent_id = each.value.scope
  body = {
    properties = merge({
      roleDefinitionId = startswith(each.value.role, "/") ? each.value.role : (
        startswith(each.value.scope, "/subscriptions/")
        ? "${join("/", slice(split("/", each.value.scope), 0, 3))}/providers/Microsoft.Authorization/roleDefinitions/${each.value.role}"
        : "/providers/Microsoft.Authorization/roleDefinitions/${each.value.role}"
      )
      principalId   = azapi_resource.identity[each.value.identity].output.properties.principalId
      principalType = "ServicePrincipal"
      description   = "Fortytwo ALZ launchpad: ${each.key}"
      }, {
      for key, value in { condition = each.value.condition, conditionVersion = "2.0" } : key => value if each.value.condition != null
    })
  }

  # A new identity takes a minute to reach every Entra ID replica. A real lack of rights still fails, after ten minutes.
  retry = { error_message_regex = ["PrincipalNotFound", "AuthorizationFailed"] }

  timeouts {
    create = "10m"
  }
}
