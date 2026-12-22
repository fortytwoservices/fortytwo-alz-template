# Firewall rules: the platform's rules, for every landing zone, in each hub's firewall policy. The firewall denies
# everything no rule allows.
#
# A policy holds rule collection groups, processed by priority, lowest first:
#   100               the platform's, here (tfvars: firewall_rules)
#   1000              landingzones, written by vending: a rule collection per landing zone, its internet access and own rules
# Azure takes one change to a policy at a time, so each group retries while another is being written.

resource "azapi_resource" "firewall_rules" {
  for_each = { for region, hub in var.hubs : region => hub if hub.firewall != null }

  type      = "Microsoft.Network/firewallPolicies/ruleCollectionGroups@2024-05-01"
  name      = "platform"
  parent_id = module.connectivity.connectivity.regions[each.key].firewall_policy_id
  body = {
    properties = {
      priority = 100
      ruleCollections = concat(
        length(var.firewall_rules.application) == 0 ? [] : [{
          ruleCollectionType = "FirewallPolicyFilterRuleCollection"
          name               = "platform-application"
          priority           = 100
          action             = { type = "Allow" }
          rules = [
            for name, rule in var.firewall_rules.application : {
              ruleType        = "ApplicationRule"
              name            = name
              description     = rule.description
              sourceAddresses = coalesce(rule.from, local.firewall_sources[each.key])
              targetFqdns     = rule.fqdns
              fqdnTags        = rule.fqdn_tags
              protocols = [for protocol in rule.protocols : {
                protocolType = split(":", protocol)[0]
                port         = tonumber(split(":", protocol)[1])
              }]
            }
          ]
        }],
        length(var.firewall_rules.network) == 0 ? [] : [{
          ruleCollectionType = "FirewallPolicyFilterRuleCollection"
          name               = "platform-network"
          priority           = 200
          action             = { type = "Allow" }
          rules = [
            for name, rule in var.firewall_rules.network : {
              ruleType             = "NetworkRule"
              name                 = name
              description          = rule.description
              sourceAddresses      = coalesce(rule.from, local.firewall_sources[each.key])
              destinationAddresses = rule.to
              destinationPorts     = rule.ports
              ipProtocols          = rule.protocols
            }
          ]
        }],
      )
    }
  }

  retry = { error_message_regex = ["AnotherOperationInProgress", "FirewallPolicyUpdateNotAllowedWhenUpdatingOrDeleting"] }

  response_export_values = []
}
