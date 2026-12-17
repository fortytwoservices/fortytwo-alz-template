locals {
  # The customer: tenant, subscriptions, regions, naming, GitHub organization (docs/configuration.md).
  customer        = yamldecode(file("${path.root}/../config/customer.yaml"))
  prefix          = tostring(local.customer.prefix)
  region          = local.customer.primary_region
  region_in_names = try(local.customer.naming.region_in_names, false)
  tags            = { ManagedBy = "fortytwo-alz", Component = "platform", Environment = var.environment }

  # The platform subscriptions. identity is optional: left out, or a placeholder (00000000-0000-0000-0000-...) while
  # identity isn't deployed.
  subscriptions = {
    for name, id in local.customer.subscriptions : name => lower(id)
    if name != "identity" || (try(id, null) != null && !startswith(try(id, ""), "00000000-0000-0000-0000-"))
  }

  # The top management group's ID, made by launchpad/prepare.sh. A customer.yaml from before top_management_group_id
  # gave its display name as top_management_group (or only name), with the ID the same but - for spaces.
  # Its children's IDs are in lib/architecture_definitions/, from when the project started.
  top_id = tostring(try(local.customer.top_management_group_id, replace(try(local.customer.top_management_group, local.customer.name), " ", "-")))

  # Launchpad's names (launchpad/locals.tf), for the pipeline identities platform gives rights to.
  launchpad_resource_group = try(local.customer.launchpad.resource_group, "rg-${local.prefix}-launchpad")
}
