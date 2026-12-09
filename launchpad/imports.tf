# What a person made before the first run (docs/launchpad-setup.md, steps 2, 4, 5 and 7), taken over on the first
# apply. After that these blocks do nothing.
#
# The vending identities are made by hand too (step 5), so that their Graph and billing roles are granted by a person
# (step 6) and launchpad needs no rights in Entra. Launchpad adds their federated credentials and Azure roles.
#
# Not imported, and never managed here: launchpad's own role assignments, the vending identities' Graph and billing
# roles (step 6), launchpad-apply's branch rule and launchpad's TFPLAN_PASSPHRASE (step 2).

import {
  to = azapi_resource.resource_group
  id = local.resource_group_id
}

import {
  to = azapi_resource.state
  id = local.storage_id
}

import {
  to = azapi_resource.container["launchpad"]
  id = "${local.storage_id}/blobServices/default/containers/launchpad"
}

import {
  for_each = toset(["launchpad-plan", "launchpad-apply", "vending-plan", "vending-apply"])
  to       = azapi_resource.identity[each.key]
  id       = "${local.resource_group_id}/providers/Microsoft.ManagedIdentity/userAssignedIdentities/${local.identity_names[each.key]}"
}

import {
  for_each = toset(["launchpad-plan", "launchpad-apply"])
  to       = azapi_resource.credential[each.key]
  id       = "${local.resource_group_id}/providers/Microsoft.ManagedIdentity/userAssignedIdentities/${local.identity_names[each.key]}/federatedIdentityCredentials/github-${each.key}"
}

import {
  for_each = toset(["launchpad-plan", "launchpad-apply"])
  to       = github_repository_environment.this[each.key]
  id       = "${local.repository}:${each.key}"
}

import {
  for_each = toset([for pair in setproduct(["launchpad-plan", "launchpad-apply"], local.variable_names) : "${pair[0]}/${pair[1]}"])
  to       = github_actions_environment_variable.this[each.key]
  id       = "${local.repository}:${split("/", each.key)[0]}:${split("/", each.key)[1]}"
}
