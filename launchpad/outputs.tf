output "identities" {
  description = "The pipeline identities, by GitHub environment: name, client ID and principal ID."
  value = {
    for key, identity in azapi_resource.identity : key => {
      name         = identity.name
      client_id    = identity.output.properties.clientId
      principal_id = identity.output.properties.principalId
    }
  }
}

output "oidc_subjects" {
  description = "The GitHub subject each identity trusts. gh api repos/<organization>/<repository>/actions/oidc/customization/sub prints the prefix GitHub issues."
  value       = { for key, credential in azapi_resource.credential : key => credential.body.properties.subject }
}

output "state" {
  description = "The state account, and the container of each root."
  value = {
    resource_group  = local.launchpad.resource_group
    storage_account = local.launchpad.storage_account
    containers      = { for root, container in azapi_resource.container : root => container.name }
  }
}

output "landingzone_resource_groups" {
  description = "Where vending makes the landing zones' identities and state accounts."
  value = {
    identities = azapi_resource.landingzone_identities.name
    state      = azapi_resource.landingzone_state.name
  }
}
