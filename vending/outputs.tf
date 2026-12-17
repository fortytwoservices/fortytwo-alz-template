# What vending made, for each landing zone, for people.
output "landingzones" {
  description = "Each landing zone by <workload>-<env>: its subscription, management group, region and address space."
  value = {
    for key, lz in local.landingzones : key => {
      subscription_id  = lz.subscription_id
      management_group = lz.decommission ? local.management_group.decommissioned : lookup(local.management_group, lz.archetype, null)
      region           = lz.region
      address_space    = lz.address_space
      decommission     = lz.decommission
    }
  }
}

output "promotion_order" {
  description = "Each workload's environments, in the order the all-environments workflow runs them."
  value       = local.workloads
}

# The landing zones' first, empty states, written by the apply (_tf-apply.yml): <account>/<container>/<key>.
output "seed_states" {
  value = [for key, lz in local.landingzones : "${lz.storage_account}/${local.state_container}/${local.state_key}" if !lz.decommission]
}
