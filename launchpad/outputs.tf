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

output "manual_grants" {
  description = "What a person grants vending-apply after the first apply (docs/launchpad-setup.md, step 10)."
  value       = <<-EOT
    # Microsoft Graph Group.Create and User.ReadBasic.All, as a Privileged Role Administrator:
    graph=$(az ad sp show --id 00000003-0000-0000-c000-000000000000 --query id -o tsv)
    for role in Group.Create User.ReadBasic.All; do
      id=$(az ad sp show --id 00000003-0000-0000-c000-000000000000 --query "appRoles[?value=='$role'].id" -o tsv)
      az rest -m POST -u https://graph.microsoft.com/v1.0/servicePrincipals/${azapi_resource.identity["vending-apply"].output.properties.principalId}/appRoleAssignments \
        -b "{\"principalId\":\"${azapi_resource.identity["vending-apply"].output.properties.principalId}\",\"resourceId\":\"$graph\",\"appRoleId\":\"$id\"}"
    done

    # Subscription creation, as the billing owner: the EA enrollment account's or MCA invoice section's
    # subscription creator role, for principal ${azapi_resource.identity["vending-apply"].output.properties.principalId}.
  EOT
}
