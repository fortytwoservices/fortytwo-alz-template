locals {
  # The customer: tenant, subscriptions, regions, naming, GitHub organization (docs/configuration.md).
  customer        = yamldecode(file("${path.root}/../config/customer.yaml"))
  prefix          = tostring(local.customer.prefix)
  region_in_names = try(local.customer.naming.region_in_names, false)
  connectivity    = "/subscriptions/${lower(local.customer.subscriptions.connectivity)}"

  # The top management group's ID (launchpad/prepare.sh; an older customer.yaml gave its display name as
  # top_management_group, with the ID the same but - for spaces). The archetypes' groups below it, as
  # platform/lib/architecture_definitions/ names them.
  top_id = tostring(try(local.customer.top_management_group_id, replace(try(local.customer.top_management_group, local.customer.name), " ", "-")))
  management_group = {
    corp           = "${local.top_id}-lz-corp"
    online         = "${local.top_id}-lz-online"
    sandbox        = "${local.top_id}-sandboxes"
    decommissioned = "${local.top_id}-decommissioned"
  }

  # Where the landing zones' identities and state accounts go: launchpad's two resource groups in the management
  # subscription (launchpad/landingzones.tf).
  management                   = "/subscriptions/${lower(local.customer.subscriptions.management)}"
  identities_resource_group_id = "${local.management}/resourceGroups/${try(local.customer.launchpad.landingzone_identities_resource_group, "rg-landingzone-identities-${local.prefix}-prod")}"
  state_resource_group         = try(local.customer.launchpad.landingzone_state_resource_group, "rg-landingzone-state-${local.prefix}-prod")
  state_resource_group_id      = "${local.management}/resourceGroups/${local.state_resource_group}"
  location                     = tostring(local.customer.primary_region)
  github_organization          = tostring(local.customer.github.organization)
  platform_repository          = tostring(local.customer.github.repository)

  # Each workload's repo: [<prefix>-]<workload>-<suffix> (customer.yaml github.landingzone_repository_prefix, _suffix).
  repository_prefix = try(tostring(local.customer.github.landingzone_repository_prefix), "")
  repository_suffix = try(tostring(local.customer.github.landingzone_repository_suffix), "infrastructure")

  # Every file under landingzones/. Only <workload>/<workload>-<env>.yaml is a landing zone; anything else is refused
  # (checks.tf).
  landingzone_paths = fileset("${path.root}/../landingzones", "**")
  landingzone_files_read = {
    for file in local.landingzone_paths : trimsuffix(basename(file), ".yaml") => merge(
      { for key, value in yamldecode(file("${path.root}/../landingzones/${file}")) : key => value },
      {
        file        = file
        workload    = dirname(file)
        environment = trimprefix(trimsuffix(basename(file), ".yaml"), "${dirname(file)}-")
        keys        = keys(yamldecode(file("${path.root}/../landingzones/${file}")))
      }
    )
    if can(regex("^[^/]+/[^/]+\\.yaml$", file)) && !endswith(file, "-github-users.yaml")
  }

  # Each workload's <workload>-github-users.yaml, by workload: who works in its repo (github.tf).
  github_users = {
    for file in local.landingzone_paths : dirname(file) => {
      file         = file
      keys         = try(keys(yamldecode(file("${path.root}/../landingzones/${file}"))), [])
      owners       = try([for login in coalesce(yamldecode(file("${path.root}/../landingzones/${file}")).owners, []) : tostring(login)], ["(not a list)"])
      contributors = try([for login in coalesce(yamldecode(file("${path.root}/../landingzones/${file}")).contributors, []) : tostring(login)], ["(not a list)"])
    }
    if can(regex("^[^/]+/[^/]+-github-users\\.yaml$", file))
  }

  # Promotion order (the all-environments workflow): a file's order: wins; else dev, test, qa, stage, prod; then the
  # rest by name.
  known_order = ["dev", "test", "qa", "stage", "prod"]

  # Each landing zone with its defaults filled in, by "<workload>-<env>" (docs/configuration.md).
  landingzones = {
    for key, lz in local.landingzone_files_read : key => {
      file            = lz.file
      workload        = lz.workload
      environment     = lz.environment
      subscription_id = lower(tostring(try(lz.subscription_id, "")))
      owner           = tostring(try(lz.owner, ""))
      archetype       = tostring(try(lz.archetype, ""))
      region          = tostring(try(lz.region, ""))
      decommission    = try(tobool(lz.decommission), false)
      # Rename the subscription to lz-<workload>-<env>.
      rename_subscription = try(tobool(lz.rename_subscription), true)
      # false: a push to main only plans this environment (APPLY_ON_PUSH, _tf-plan.yml).
      apply_on_push = try(tobool(lz.github.apply_on_push), true)
      order         = try(tonumber(lz.order), contains(local.known_order, lz.environment) ? index(local.known_order, lz.environment) + 1 : 100)

      address_space = try(tostring(lz.network.address_space), null)
      subnets = {
        for name, subnet in try(lz.network.subnets, {}) : name => {
          address_prefix = try(tostring(subnet.address_prefix), null)
          routes = {
            for route_name, route in try(subnet.routes, {}) : route_name => {
              address_prefix = try(tostring(route.address_prefix), "")
              next_hop       = try(tostring(route.next_hop), "")
            }
          }
        }
      }

      internet_access = try(tobool(lz.internet_access), true)
      # This landing zone's own firewall rules (firewall.tf). The source is always its address space.
      firewall = {
        application = {
          for name, rule in try(lz.firewall.application, {}) : name => {
            description = try(tostring(rule.description), null)
            fqdns       = try([for fqdn in rule.fqdns : tostring(fqdn)], [])
            fqdn_tags   = try([for tag in rule.fqdn_tags : tostring(tag)], [])
            protocols   = try([for protocol in rule.protocols : tostring(protocol)], [])
          }
        }
        network = {
          for name, rule in try(lz.firewall.network, {}) : name => {
            description = try(tostring(rule.description), null)
            to          = try([for address in rule.to : tostring(address)], [])
            ports       = try([for port in rule.ports : tostring(port)], [])
            protocols   = try([for protocol in rule.protocols : tostring(protocol)], [])
          }
        }
      }
      # Each listed role's members, as given: UPNs, or object IDs. An empty or blank list makes the group with no members.
      rbac_entra_groups = {
        for role, members in try(lz.rbac_entra_groups, {}) : role => try([for member in coalesce(members, []) : tostring(member)], ["(not a list)"])
      }
      # The workload's repo, one per workload.
      repository      = join("-", compact([local.repository_prefix, lz.workload, local.repository_suffix]))
      reviewers       = { teams = try(lz.github.reviewers.teams, []), users = try(lz.github.reviewers.users, []) }
      storage_account = try(tostring(lz.state.storage_account), replace(lower("st${local.prefix}${key}"), "/[^a-z0-9]/", ""))

      # Names: platform's hub in the landing zone's region, and the landing zone's own suffix.
      name_suffix     = local.landingzone_name_suffix[key]
      suffix          = local.landingzone_suffix[key]
      suffix_region   = local.landingzone_suffix_region[key]
      hub_name_suffix = try(local.platform_name_suffix[lz.region], null)

      # A sandbox is isolated: no peering, no route tables, no firewall rules.
      connected = try(lz.archetype, "") != "sandbox"
    }
  }

  # Each workload's environments in promotion order.
  workloads = {
    for workload in distinct([for lz in local.landingzones : lz.workload]) : workload => [
      for pair in sort([for key, lz in local.landingzones : format("%04d/%s", lz.order, lz.environment) if lz.workload == workload]) :
      split("/", pair)[1]
    ]
  }
}
