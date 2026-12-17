# The landing zones' firewall rules: one rule collection group, landingzones (priority 1000), in each hub's firewall
# policy, with each landing zone's own rule collections. One group, because a policy holds at most 90 groups; the
# platform's group (platform, priority 100) is platform's. Every rule's source is its landing zone's address space.
# - <workload>-<env>-application: internet_access (HTTP and HTTPS to any name), then the file's application rules;
# - <workload>-<env>-network: the file's network rules.
# Sandboxes, decommissioned landing zones and hubs without a firewall get none.

locals {
  # The landing zones with rules, by region, in a fixed order: each collection's priority follows from it.
  firewalled = {
    for key, lz in local.landingzones : key => lz
    if lz.connected && !lz.decommission && lz.address_space != null && try(local.hubs[lz.region].firewall_policy_id, null) != null
  }

  rule_collections = {
    for region, hub in local.hubs : region => flatten([
      for index, key in sort([for key, lz in local.firewalled : key if lz.region == region]) : [
        for collection in [
          {
            name     = "${key}-application"
            priority = 100 + index * 10
            rules = concat(
              local.firewalled[key].internet_access ? [{
                ruleType        = "ApplicationRule"
                name            = "internet"
                description     = "internet_access: HTTP and HTTPS to any name."
                sourceAddresses = [local.firewalled[key].address_space]
                targetFqdns     = ["*"]
                fqdnTags        = []
                protocols       = [{ protocolType = "Http", port = 80 }, { protocolType = "Https", port = 443 }]
              }] : [],
              [
                for name, rule in local.firewalled[key].firewall.application : {
                  ruleType        = "ApplicationRule"
                  name            = name
                  description     = coalesce(rule.description, "${key}: ${name}")
                  sourceAddresses = [local.firewalled[key].address_space]
                  targetFqdns     = rule.fqdns
                  fqdnTags        = rule.fqdn_tags
                  protocols       = [for protocol in rule.protocols : { protocolType = split(":", protocol)[0], port = tonumber(split(":", protocol)[1]) }]
                }
              ],
            )
          },
          {
            name     = "${key}-network"
            priority = 105 + index * 10
            rules = [
              for name, rule in local.firewalled[key].firewall.network : {
                ruleType             = "NetworkRule"
                name                 = name
                description          = coalesce(rule.description, "${key}: ${name}")
                sourceAddresses      = [local.firewalled[key].address_space]
                destinationAddresses = rule.to
                destinationPorts     = rule.ports
                ipProtocols          = rule.protocols
              }
            ]
          },
          ] : {
          ruleCollectionType = "FirewallPolicyFilterRuleCollection"
          name               = collection.name
          priority           = collection.priority
          action             = { type = "Allow" }
          rules              = collection.rules
        } if length(collection.rules) > 0
      ]
    ])
  }
}

resource "azapi_resource" "firewall_rules" {
  for_each = { for region, hub in local.hubs : region => hub if hub.firewall_policy_id != null }

  type      = "Microsoft.Network/firewallPolicies/ruleCollectionGroups@2024-05-01"
  name      = "landingzones"
  parent_id = each.value.firewall_policy_id
  body = {
    properties = {
      priority        = 1000
      ruleCollections = local.rule_collections[each.key]
    }
  }

  # Azure takes one change to a policy at a time.
  retry = { error_message_regex = ["AnotherOperationInProgress", "FirewallPolicyUpdateNotAllowedWhenUpdatingOrDeleting"] }

  response_export_values = []
}
