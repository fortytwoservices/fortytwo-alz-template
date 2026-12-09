# The pipeline identities: plan and apply for launchpad and vending (made by hand, imported) and platform. Each trusts
# exactly one GitHub environment of this repo, of the same name: the plan identity <root>-plan, which any branch may
# use, and the apply identity <root>-apply, which only main may use, after review.

resource "azapi_resource" "identity" {
  for_each = local.environments

  type                   = "Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31"
  name                   = local.identity_names[each.key]
  parent_id              = azapi_resource.resource_group.id
  location               = local.launchpad.location
  tags                   = local.tags
  response_export_values = ["properties.principalId", "properties.clientId"]

  # A new identity is a new principal: its role assignments, and the Graph and billing roles granted by hand to
  # vending-apply (docs/launchpad-setup.md), would be lost.
  lifecycle {
    prevent_destroy = true
  }
}

resource "azapi_resource" "credential" {
  for_each = local.environments

  type      = "Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31"
  name      = "github-${each.key}"
  parent_id = azapi_resource.identity[each.key].id
  body = {
    properties = {
      issuer    = "https://token.actions.githubusercontent.com"
      audiences = ["api://AzureADTokenExchange"]
      subject   = "${local.subject_prefix}:environment:${each.key}"
    }
  }
}
