# One landing zone for each environment file: az-tf-mlz-landingzone, for_each over local.landingzones. It makes:
# - the subscription named in the file (subscription_id), moved from <top>-unused-subscriptions into the landing
#   zone's management group (archetype). Vending never creates a subscription;
# - the spoke network and its peering, the plan and apply identities, the state account;
# - the Entra groups in rbac_entra_groups: one per key, with that role on the subscription, owned by the landing
#   zone's owner (docs/configuration.md);
# - the landing zone repo (once per workload) with its environments, variables and workflow files
#   (templates/landingzone/).
# Each environment's GitHub environments get AZURE_*, TFSTATE_* and LANDINGZONE: the landing zone's facts as JSON
# (network IDs and names, address space, subnets, NSGs, route table, DNS servers, groups, tags), matching
# templates/landingzone/terraform/variables.tf. From mlz-core: vending/terraform/main.tf.
