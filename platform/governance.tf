# Governance: the management group tree under the top group, the ALZ policies, and the platform subscriptions in their
# groups (Azure/avm-ptn-alz/azurerm, with the library in lib/).

locals {
  top_group = "/providers/Microsoft.Management/managementGroups/${local.top_id}"

  # The Private Link DNS zones: connectivity makes them in this resource group of the connectivity subscription.
  # The policies need it before the zones exist.
  private_dns_resource_group = "rg-privatedns-${local.name_suffix[local.region]}"

  # The policy that links landing zones' private endpoints to those zones needs rights on them. ALZ would give its
  # identity Network Contributor on each zone, which fails while the zones don't exist yet. Instead it gets Private
  # DNS Zone Contributor on the connectivity subscription (private_dns_zone_role below), and none on each zone: every
  # zone parameter of ALZ's Deploy-Private-DNS-Zones set, from the ALZ library. Check it again when the library changes.
  private_dns_zone_parameters = jsondecode(file("${path.module}/private-dns-zone-parameters.json"))

  # The platform subscriptions, each in its own group.
  subscription_placement = {
    for name, id in local.subscriptions : name => {
      subscription_id       = id
      management_group_name = "${local.top_id}-${name}"
    }
  }

  # Vending owns the subscriptions in the groups it moves them between, and reads them: its pipeline identities, from
  # launchpad. Vending-plan reads them already, through its Reader role on the top group.
  vending_groups = ["landing-zones", "sandboxes", "unused-subscriptions", "decommissioned"]
}

data "azapi_client_config" "current" {}

# The management groups' IDs are in lib/architecture_definitions/, written when the project started
# (launchpad/prepare.sh): the top group's, and below it <top>-<name>, which platform and vending build too.
locals {
  architecture = jsondecode(file("${path.module}/lib/architecture_definitions/fortytwo.alz_architecture_definition.json"))
}

resource "terraform_data" "architecture" {
  input = local.top_id

  lifecycle {
    precondition {
      condition = alltrue([
        for group in local.architecture.management_groups :
        group.parent_id == null ? group.id == local.top_id : startswith(group.id, "${local.top_id}-")
      ])
      error_message = "lib/architecture_definitions/fortytwo.alz_architecture_definition.json: the top group's id must be customer.yaml's top_management_group_id, ${local.top_id}, and every other group's start with ${local.top_id}-. launchpad/prepare.sh writes them."
    }
  }
}

module "alz" {
  source  = "Azure/avm-ptn-alz/azurerm"
  version = "0.24.0"

  architecture_name  = "fortytwo" # lib/architecture_definitions/fortytwo.alz_architecture_definition.json
  parent_resource_id = data.azapi_client_config.current.tenant_id
  location           = local.region
  enable_telemetry   = false

  policy_default_values = {
    allowed_locations                           = jsonencode({ value = var.allowed_regions })
    email_security_contact                      = jsonencode({ value = var.security_contact })
    resource_group_location                     = jsonencode({ value = local.region })
    log_analytics_workspace_id                  = jsonencode({ value = local.management_ids.workspace })
    ama_user_assigned_managed_identity_id       = jsonencode({ value = local.management_ids.ama_identity })
    ama_user_assigned_managed_identity_name     = jsonencode({ value = local.management_names.ama_identity })
    ama_change_tracking_data_collection_rule_id = jsonencode({ value = local.management_ids.change_tracking })
    ama_vm_insights_data_collection_rule_id     = jsonencode({ value = local.management_ids.vm_insights })
    ama_mdfc_sql_data_collection_rule_id        = jsonencode({ value = local.management_ids.defender_sql })
    private_dns_zone_subscription_id            = jsonencode({ value = local.subscriptions.connectivity })
    private_dns_zone_resource_group_name        = jsonencode({ value = local.private_dns_resource_group })
    private_dns_zone_region                     = jsonencode({ value = local.region })
  }

  # No role assignment on each Private Link zone: private_dns_zone_role below covers them all.
  override_policy_definition_parameter_assign_permissions_unset = local.private_dns_zone_parameters

  # The policies point at management's resources, so they are assigned after those exist.
  policy_assignments_dependencies = [
    module.management.resource_id,
    module.management.user_assigned_identity,
    module.management.data_collection_rule_resource_ids,
  ]

  subscription_placement = local.subscription_placement

  # Azure can answer the read just after creating a policy definition with "not found": retry it, as the module already
  # retries a management group that isn't readable yet (met on the first apply, 2026-12-10).
  retries = {
    policy_definitions     = { error_message_regex = ["AuthorizationFailed", "PolicyDefinitionNotFound"] }
    policy_set_definitions = { error_message_regex = ["AuthorizationFailed", "PolicySetDefinitionNotFound"] }
  }
}

# Deploy-Private-DNS-Zones' identity may manage every Private Link zone in the connectivity subscription, before and
# after the zones exist (see private_dns_zone_parameters).
resource "azapi_resource" "private_dns_zone_role" {
  for_each = { for key, id in module.alz.policy_assignment_resource_ids : key => id if endswith(key, "/Deploy-Private-DNS-Zones") }

  type = "Microsoft.Authorization/roleAssignments@2022-04-01"
  # Azure can't change an assignment's principal, so a new identity (a policy assignment made again) makes a new one.
  name      = uuidv5("url", "fortytwo-alz/${local.top_id}/private-dns-zone-role/${each.key}/${module.alz.policy_assignment_identity_ids[each.key]}")
  parent_id = "/subscriptions/${local.subscriptions.connectivity}"
  body = {
    properties = {
      roleDefinitionId = "/subscriptions/${local.subscriptions.connectivity}/providers/Microsoft.Authorization/roleDefinitions/b12aa53e-6015-4669-85d0-8515ebb3ae7f" # Private DNS Zone Contributor
      principalId      = module.alz.policy_assignment_identity_ids[each.key]
      principalType    = "ServicePrincipal"
      description      = "Platform: ${each.key} links private endpoints to the Private Link zones."
    }
  }
  # A policy assignment's new identity can take a minute to reach every Entra ID replica.
  retry = { error_message_regex = ["PrincipalNotFound"] }

  response_export_values = []
}

# Diagnostic settings need the Microsoft.Insights provider in their subscription, and a new subscription may not have
# it: the firewall's and gateways' diagnostic settings, and the policies that deploy them, would fail.
resource "azapi_resource_action" "insights_provider" {
  for_each = local.subscriptions

  type        = "Microsoft.Resources/providers@2021-04-01"
  resource_id = "/subscriptions/${each.value}/providers/Microsoft.Insights"
  action      = "register"
  method      = "POST"
}

data "azapi_resource" "vending_apply" {
  type      = "Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31"
  name      = "id-${local.prefix}-vending-apply"
  parent_id = "/subscriptions/${local.subscriptions.management}/resourceGroups/${local.launchpad_resource_group}"

  response_export_values = ["properties.principalId"]
}

# Vending-apply owns the groups landing zone subscriptions move between: it moves a subscription from Unused
# Subscriptions to its archetype's group, and on to Decommissioned.
resource "azapi_resource" "vending_owner" {
  for_each = toset(local.vending_groups)

  type      = "Microsoft.Authorization/roleAssignments@2022-04-01"
  name      = uuidv5("url", "fortytwo-alz/${local.top_id}/vending-apply/${each.key}/${data.azapi_resource.vending_apply.output.properties.principalId}")
  parent_id = "${local.top_group}-${each.key}"
  body = {
    properties = {
      roleDefinitionId = "/providers/Microsoft.Authorization/roleDefinitions/8e3af657-a8ff-443c-a75c-2fe8c4bcb635" # Owner
      principalId      = data.azapi_resource.vending_apply.output.properties.principalId
      principalType    = "ServicePrincipal"
      description      = "Platform: vending-apply moves landing zone subscriptions between these groups."
    }
  }

  response_export_values = []

  # The groups come from the ALZ module.
  depends_on = [module.alz]
}
