# Checks on landingzones/, before anything is made. Every problem in every file is listed, and the plan stops.

locals {
  # The keys a landing zone's file may have (docs/configuration.md). Any other is refused, so a misspelt key is never
  # quietly ignored.
  allowed_keys = [
    "subscription_id", "owner", "archetype", "region", "network", "internet_access", "firewall", "rbac_entra_groups",
    "github", "state", "order", "decommission", "rename_subscription",
  ]

  # Every address range named anywhere, and where it starts and how many addresses it holds, as numbers. A range that
  # isn't one (or has host bits set, like 10.0.0.5/24) gets no entry: is_range is false.
  all_ranges = toset(compact(flatten([
    [for lz in local.landingzones : concat([lz.address_space], [for subnet in lz.subnets : subnet.address_prefix])],
    [for hub in local.hubs : concat(hub.address_space, hub.landingzone_ranges)],
    local.platform_ranges,
  ])))
  range = {
    for cidr in local.all_ranges : cidr => {
      first = sum([for i, octet in split(".", cidrhost(cidr, 0)) : tonumber(octet) * pow(256, 3 - i)])
      size  = pow(2, 32 - tonumber(split("/", cidr)[1]))
    }
    if can(regex("^[0-9]{1,3}(\\.[0-9]{1,3}){3}/[0-9]{1,2}$", cidr)) && can(cidrhost(cidr, 0)) && try(cidrhost(cidr, 0) == split("/", cidr)[0], false)
  }
  is_range = { for cidr in local.all_ranges : cidr => contains(keys(local.range), cidr) }

  # The landing zones whose network takes part in the checks: connected, and not being taken away.
  networked = { for key, lz in local.landingzones : key => lz if lz.connected && !lz.decommission && lz.address_space != null }

  problems = {
    for key, lz in local.landingzones : key => compact(concat(
      [
        can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", lz.workload)) ? "" : "the folder name, ${lz.workload}, may hold only lower-case letters, digits and hyphens",
        startswith(basename(lz.file), "${lz.workload}-") ? "" : "the file name must be ${lz.workload}-<environment>.yaml",
        can(regex("^[a-z0-9]+$", lz.environment)) ? "" : "the environment, ${lz.environment}, may hold only lower-case letters and digits",
        length(setsubtract(local.landingzone_files_read[key].keys, local.allowed_keys)) == 0 ? "" : "unknown keys: ${join(", ", setsubtract(local.landingzone_files_read[key].keys, local.allowed_keys))}",
        can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", lz.subscription_id)) ? "" : "subscription_id must be a subscription ID",
        length([for other in local.landingzones : other if other.subscription_id == lz.subscription_id]) == 1 ? "" : "subscription_id ${lz.subscription_id} is another landing zone's too",
        lz.owner != "" ? "" : "owner is required: a user's UPN",
        contains(["corp", "online", "sandbox"], lz.archetype) ? "" : "archetype must be corp, online or sandbox",
        lz.region == "" ? "region is required" : (
          contains(keys(local.region_code), lz.region) ? "" : "region ${lz.region} is not one vending knows (vending/naming.tf: region_code)"
        ),
        lz.region == "" || !lz.connected || contains(keys(local.hubs), lz.region) ? "" : "region ${lz.region} has no hub (platform/tfvars/prod: hubs)",
        length(setsubtract(keys(lz.rbac_entra_groups), ["owner", "contributor", "reader"])) == 0 ? "" : "rbac_entra_groups may have only owner, contributor and reader",
        lz.connected || (length(lz.firewall.application) + length(lz.firewall.network) == 0) ? "" : "a sandbox has no firewall rules: it isn't connected to the hub",
        can(regex("^[a-z0-9]{3,24}$", lz.storage_account)) ? "" : "the state account's name, ${lz.storage_account}, must be 3 to 24 lowercase letters and digits: give a shorter one in state.storage_account",
        lz.decommission || lz.owner == "" || contains(keys(local.user_ids), lower(lz.owner)) ? "" : "owner ${lz.owner} isn't a user in Entra ID",
        length(lz.reviewers.teams) + length(lz.reviewers.users) <= 6 ? "" : "github.reviewers: GitHub allows at most 6 reviewers on an environment",
      ],
      # The groups' members: users by UPN, which must exist, or groups and service principals by object ID.
      [
        for pair in flatten([for role, members in lz.rbac_entra_groups : [for member in members : { role = role, member = member }]]) : (
          can(regex("^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$", pair.member)) ||
          (strcontains(pair.member, "@") && (lz.decommission || contains(keys(local.user_ids), lower(pair.member))))
        ) ? "" : "rbac_entra_groups.${pair.role}: ${pair.member} is neither a user in Entra ID (UPN) nor an object ID"
      ],
      # Firewall rules.
      [
        for name, rule in lz.firewall.application : (
          length(rule.fqdns) + length(rule.fqdn_tags) > 0 && length(rule.protocols) > 0 &&
          alltrue([for protocol in rule.protocols : can(regex("^(Http|Https|Mssql):[0-9]{1,5}$", protocol))])
        ) ? "" : "firewall.application.${name} needs fqdns or fqdn_tags, and protocols such as Https:443 (Http, Https or Mssql)"
      ],
      [
        for name, rule in lz.firewall.network : (
          length(rule.to) > 0 && length(rule.ports) > 0 && length(rule.protocols) > 0 &&
          alltrue([for protocol in rule.protocols : contains(["TCP", "UDP", "ICMP", "Any"], protocol)]) &&
          alltrue([for port in rule.ports : can(regex("^([0-9]{1,5}(-[0-9]{1,5})?|\\*)$", port))])
        ) ? "" : "firewall.network.${name} needs to (addresses, ranges or service tags), ports (443, 8000-8080 or *) and protocols (TCP, UDP, ICMP or Any)"
      ],
      # The network. A sandbox may leave it out.
      lz.address_space == null ? [lz.connected ? "network.address_space is required" : ""] : concat(
        [
          local.is_range[lz.address_space] ? "" : "network.address_space ${lz.address_space} is not an address range (such as 10.42.16.0/24)",
          length(lz.subnets) > 0 ? "" : "network.subnets needs at least one subnet",
        ],
        !lz.connected || !local.is_range[lz.address_space] || !contains(keys(local.hubs), lz.region) ? [] : [
          anytrue([
            for supernet in local.hubs[lz.region].landingzone_ranges : try(
              local.range[lz.address_space].first >= local.range[supernet].first &&
              local.range[lz.address_space].first + local.range[lz.address_space].size <= local.range[supernet].first + local.range[supernet].size,
            false)
            ]) ? "" : (length(local.hubs[lz.region].landingzone_ranges) == 0
            ? "the hub in ${lz.region} has no landing zone ranges yet: platform makes them (ipg-landingzones-${lz.hub_name_suffix}, from customer.yaml's network)"
          : "network.address_space ${lz.address_space} is outside the hub's landing zone ranges (${join(", ", local.hubs[lz.region].landingzone_ranges)})"),
        ],
        !lz.connected || !local.is_range[lz.address_space] ? [] : [
          anytrue([
            for space in flatten([for hub in local.hubs : hub.address_space]) : try(
              local.range[lz.address_space].first < local.range[space].first + local.range[space].size &&
              local.range[space].first < local.range[lz.address_space].first + local.range[lz.address_space].size,
            false)
          ]) ? "network.address_space ${lz.address_space} overlaps a hub" : "",
          anytrue([
            for space in local.platform_ranges : try(
              local.range[lz.address_space].first < local.range[space].first + local.range[space].size &&
              local.range[space].first < local.range[lz.address_space].first + local.range[lz.address_space].size,
            false)
          ]) ? "network.address_space ${lz.address_space} overlaps the platform's management or identity network" : "",
          join(", ", [
            for other_key, other in local.networked : other_key if other_key != key && local.is_range[other.address_space] && (
              local.range[lz.address_space].first < local.range[other.address_space].first + local.range[other.address_space].size &&
              local.range[other.address_space].first < local.range[lz.address_space].first + local.range[lz.address_space].size
            )
          ]) == "" || lz.decommission ? "" : "network.address_space ${lz.address_space} overlaps another landing zone's",
        ],
        flatten([
          for name, subnet in lz.subnets : subnet.address_prefix == null ? ["network.subnets.${name}.address_prefix is required"] : [
            local.is_range[subnet.address_prefix] ? "" : "network.subnets.${name}.address_prefix ${subnet.address_prefix} is not an address range",
            !local.is_range[subnet.address_prefix] || !local.is_range[lz.address_space] || try(
              local.range[subnet.address_prefix].first >= local.range[lz.address_space].first &&
              local.range[subnet.address_prefix].first + local.range[subnet.address_prefix].size <= local.range[lz.address_space].first + local.range[lz.address_space].size,
            false) ? "" : "network.subnets.${name}.address_prefix ${subnet.address_prefix} is outside the address space",
            join(", ", [
              for route_name, route in subnet.routes : route_name if !(
                can(cidrhost(route.address_prefix, 0)) && (
                  contains(["firewall", "internet", "virtualnetworkgateway", "none"], lower(route.next_hop)) ||
                  can(cidrhost("${route.next_hop}/32", 0))
                )
              )
            ]) == "" ? "" : "network.subnets.${name}.routes need an address_prefix and a next_hop: firewall, an address, Internet, VirtualNetworkGateway or None",
            length([
              for route in subnet.routes : route if lower(route.next_hop) == "firewall"
            ]) == 0 || try(local.hubs[lz.region].firewall_private_ip, null) != null ? "" : "network.subnets.${name}.routes go to the firewall, but the hub in ${lz.region} has none",
            length([
              for other_name, other in lz.subnets : other_name if other_name != name && other.address_prefix != null && try(
                local.range[subnet.address_prefix].first < local.range[other.address_prefix].first + local.range[other.address_prefix].size &&
                local.range[other.address_prefix].first < local.range[subnet.address_prefix].first + local.range[subnet.address_prefix].size,
              false)
            ]) == 0 ? "" : "network.subnets.${name} overlaps another subnet",
          ]
        ]),
      ),
    ))
  }

  # Anything under landingzones/ that isn't <workload>/<workload>-<env>.yaml.
  stray_files = [for file in local.landingzone_paths : file if !can(regex("^[^/]+/[^/]+\\.yaml$", file))]

  # The repos' people, and what the pipeline must pass to make the repos.
  github_problems = concat(
    flatten([
      for workload, users in local.github_users : [
        for problem in compact(concat(
          [
            basename(users.file) == "${workload}-github-users.yaml" ? "" : "the file name must be ${workload}-github-users.yaml",
            contains(keys(local.workloads), workload) ? "" : "no landing zone in landingzones/${workload}/ for this file's repo",
            length(setsubtract(users.keys, ["owners", "contributors"])) == 0 ? "" : "unknown keys: ${join(", ", setsubtract(users.keys, ["owners", "contributors"]))}",
            length(setintersection(users.owners, users.contributors)) == 0 ? "" : "in both owners and contributors: ${join(", ", setintersection(users.owners, users.contributors))}",
          ],
          [for login in concat(users.owners, users.contributors) : can(regex("^[A-Za-z0-9](-?[A-Za-z0-9])*$", login)) ? "" : "${login} isn't a GitHub login"],
        )) : "landingzones/${users.file}: ${problem}"
      ]
    ]),
    length(local.workloads) == 0 || var.github_app_slug != "" ? [] : [
      "the pipeline didn't pass the deploy App's slug (TF_VAR_github_app_slug, from Fortytwo ALZ v0.11.0): vending lets the App past each landing zone repo's ruleset",
    ],
  )

  problem_lines = concat(
    [for file in local.stray_files : "landingzones/${file}: not a landing zone. Only landingzones/<workload>/<workload>-<env>.yaml is."],
    local.github_problems,
    flatten([for key, list in local.problems : [for problem in list : "landingzones/${local.landingzones[key].file}: ${problem}"]]),
  )
}

resource "terraform_data" "landingzone_checks" {
  lifecycle {
    precondition {
      condition     = length(local.problem_lines) == 0
      error_message = "The landing zone files have problems:\n- ${join("\n- ", local.problem_lines)}"
    }
  }
}
