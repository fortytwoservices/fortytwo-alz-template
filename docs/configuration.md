# Configuration (draft)

> **Synced from Fortytwo: don't edit this file in a customer repo.** It comes with each Fortytwo ALZ release,
> through the sync's pull request. The "Fortytwo synced files integrity check" fails when it differs from the
> release, and the next sync would replace it. Put your own documentation in other files in `docs/`.

The customer's settings, read by Terraform with `yamldecode`. Each root checks them with `validation` and `check`
blocks. The schema is a draft and will settle as the roots are built.

## `config/customer.yaml`

Read by launchpad, platform and vending. A key added in a later release must be optional, with a default.

| Key | Required | Meaning |
|---|---|---|
| `name` | yes | The customer's name |
| `prefix` | yes | 2 to 8 lower-case letters and digits: the customer's code in every name. Quote it if it is all digits (`"42"`), or YAML reads a number |
| `tenant_id` | yes | The Entra tenant |
| `primary_region` | yes | Where launchpad's and the platform's shared resources go |
| `top_management_group_id` | yes | The top management group's **ID**, not its display name. Everything is built below it. `prepare.sh` asks for it, makes the group if it doesn't exist, and writes it here. Its display name plays no part. Older files gave the display name as `top_management_group`, with the ID the same but hyphens for spaces: that is still read when `top_management_group_id` isn't set |
| `subscriptions` | yes | `management` and `connectivity`: subscription IDs. `identity` is optional while identity isn't deployed: leave it out, or give a placeholder (`00000000-0000-0000-0000-…`) |
| `network.address_space` | yes | One IPv4 range for every network in Azure, in every region: the hubs, the management and identity networks and all landing zones, for example `10.42.0.0/16`. It must not overlap on-premises, or any other network it will be connected to. `prepare.sh` asks for it. Platform reads it; vending checks every landing zone against it |
| `network.regions` | no | Each region's part of `network.address_space`, by region, with hubs in more than one: `{ swedencentral: 10.42.0.0/17, norwayeast: 10.42.128.0/17 }`. Every hub's region needs one; each is inside `network.address_space`, and the parts don't overlap. Without it, `primary_region` has all of `network.address_space`. A region is a range (as above), or the long form below, to set its platform networks' ranges. [The platform's networks](#the-platforms-networks) |
| `network.regions.<region>.range` | no | The long form's range: the region's part, for its landing zones. Default, with one region only: `network.address_space` |
| `network.regions.<region>.connectivity` | no | The hub's range, a /24 or larger. Default: the first /22 of the region's range, which must then be a /21 or larger |
| `network.regions.<region>.management` | no | The management network's range. Default: none, and no management network |
| `network.regions.<region>.identity` | no | The identity network's range. Default: none, and no identity network. Needs `subscriptions.identity` |
| `github.organization`, `github.repository` | yes | This repo. The case of the letters doesn't matter: the identities trust the names as GitHub spells them |
| `github.plan` | no | `enterprise` (default) or `team`. Team allows no reviewers on environments in private repos: there an apply runs as soon as it starts. To have a person start each apply, set `github.apply_on_push` to false |
| `github.apply_on_push` | no | Whether a push to `main` plans and applies, or only plans. `true` or `false` for launchpad, platform and vending together, or one each: `{ launchpad: true, platform: false, vending: true }`. Default true. Only planned, a root applies when someone runs its workflow by hand with `apply` ([workflows.md](workflows.md#applying)) |
| `github.reviewers` | on Enterprise | `teams` (slugs) and `users` (logins) who approve each apply. They need access to the repo |
| `github.require_approval` | no | true: someone other than its author approves a pull request to `main`. Default true. Replaces `github.required_approvals` (a number), which is still read when this isn't set |
| `github.admins_bypass` | no | Repository admins may merge without that approval. Default false. Changing it makes the `main` ruleset again: for the seconds in between, `main` is unprotected |
| `github.landingzone_repository_prefix`, `github.landingzone_repository_suffix` | no | The landing zone repos' names: `<prefix>-<workload>-<suffix>`. No prefix by default; the suffix is `infrastructure` by default. With prefix `alz`: `alz-app1-infrastructure` |
| `github.runner_labels` | no | The runner labels every workflow runs on, in this repo and in every landing zone repo: a job runs on a runner that has all of them, for example `[self-hosted, linux, azure]`. Default `[ubuntu-latest]`, GitHub's hosted runners. Launchpad sets it as `RUNS_ON` here, vending on each landing zone repo. What a self-hosted runner needs: [workflows.md](workflows.md#self-hosted-runners) |
| `fortytwo.sync_templates` | no | false: the landing zone template (`templates/`) is the customer's own, and the Fortytwo sync leaves it alone. Default true. Launchpad sets it as `FORTYTWO_SYNC_TEMPLATES` |
| `private_networking.private_endpoints` | no | true: every state account, launchpad's and each landing zone's, and each service platform makes with a public endpoint, gets a private endpoint in the subnet `private_endpoints` of the management network in its region. Default false. [Private networking](#private-networking) |
| `private_networking.private_dns_zones_resource_group_id` | no | The resource group of the Private Link zones the endpoints' names go in (`privatelink.blob.core.windows.net` and the others): `/subscriptions/<id>/resourceGroups/<group>`. Default: platform's, in the connectivity subscription |
| `private_networking.public_network_access` | no | false: the state accounts and platform's services take nothing but their private endpoints. Default true. Needs `private_endpoints`, applied first, and self-hosted runners in `github.runner_labels` |
| `launchpad` | no | `resource_group`, `storage_account` and `location` of what setup steps 4 and 5 made. Default `rg-<prefix>-launchpad`, `st<prefix>launchpadprod`, `primary_region`. `landingzone_identities_resource_group` and `landingzone_state_resource_group`: where vending makes the landing zones' identities and state accounts, default `rg-landingzone-identities-<prefix>-prod` and `rg-landingzone-state-<prefix>-prod` |

### The platform's networks

Each region with a hub has up to three networks of the platform's own, besides its landing zones':

| Network | Range | Made |
|---|---|---|
| The hub, `vnet-hub-<suffix>` in connectivity | `connectivity`, or by default the first /22 of the region's range | Always |
| `vnet-management-<suffix>` in management | `management` | Only when its range is given |
| `vnet-identity-<suffix>` in identity | `identity` | Only when its range is given; identity's subscription is needed then, and only then |

```yaml
network:
  address_space: 10.42.0.0/16
  regions:
    swedencentral:
      range: 10.42.0.0/17          # its landing zones' part
      connectivity: 10.42.0.0/24   # the hub
      management: 10.42.1.0/24
      identity: 10.42.2.0/25
```

- **Where they go:** anywhere inside `network.address_space`, inside the region's range or outside it. Landing zones keep out of them: vending refuses a landing zone that overlaps a hub, a management or an identity network.
- **The checks:** a plan stops when a range isn't one, is outside `network.address_space`, overlaps another of the platform's networks or another region's range, when a hub is smaller than a /24, or when a network is set in a region without a hub.
- **The hub's subnets** have a fixed place in its range, so that turning on a part later moves nothing else. A /23 or larger keeps the layout hubs have always had (the firewall's subnets and `GatewaySubnet` first, then Bastion and the DNS resolver in the second /24). A /24 is packed: the firewall's two /26s and `GatewaySubnet` as before, then the resolver's two /28s and Bastion's /26.
- **The management and identity networks** are made like a landing zone's: in their own subscription and resource group (`rg-<role>-network-<suffix>`), with the hub's DNS servers, peered with the hub both ways, each subnet with its own NSG, and everything (`0.0.0.0/0`) routed to the hub's firewall. By default they have one subnet, the whole range; `platform_network_subnets` in `platform.tfvars` splits them. The platform's firewall rules (`firewall_rules`) apply to them too.
- **Subnets of your own in a hub:** `platform_network_subnets` in `platform.tfvars`, under `"<region>/connectivity"`, adds subnets beside the hub's own, named `snet-<name>-hub-<suffix>`. Each gets its own NSG and, with a firewall, the hub's route table `rt-hub-<suffix>`: everything (`0.0.0.0/0`) to the firewall. They can't use the places the layout keeps, whether or not that part is turned on, so turning on Bastion, a gateway or the resolver later never meets a subnet of yours. What is free, with the hub at `10.42.0.0/22`:

  | Hub | Free for your subnets |
  |---|---|
  | /22 | `10.42.0.160/27`, `10.42.0.192/26`, `10.42.1.96/27`, `10.42.1.128/25`, and the whole second /23, `10.42.2.0/23` |
  | /23 | the same, but for the second /23 |
  | /24 | nothing: the packed layout takes it all |

  ```hcl
  platform_network_subnets = {
    "swedencentral/connectivity" = { appliances = "10.42.2.0/26" }
    "swedencentral/management"   = { private_endpoints = "10.42.4.0/26" }
    "swedencentral/identity"     = { domain_controllers = "10.42.5.0/27", servers = "10.42.5.32/27" }
  }
  ```

  **The firewall doesn't stand between a landing zone and a hub subnet.** A landing zone sends everything
  (`0.0.0.0/0`) to the firewall, but its peering gives it the hub's range as a more specific route, so it reaches a
  subnet in the hub straight over the peering. What must sit behind the firewall, such as private endpoints, belongs
  in the management or identity network: those are peered with the hub only, so a landing zone reaches them through
  the firewall.
- **Decide the ranges before the first platform apply.** Changing a range later replaces the network, and what is in it.
- **Networks that exist already** can be taken over at their own ranges, with import blocks for the network and its subnets: their subnets must then match the layout above.

### Private networking

For when the workflows run on self-hosted runners in the customer's network
([workflows.md](workflows.md#self-hosted-runners)). What has a public endpoint then gets a private endpoint, and its
public access goes:
- **The state accounts:** launchpad does its own account, vending each landing zone's.
- **Platform's services:** each service platform makes with a public endpoint follows the same settings
  (`platform/private-endpoints.tf`). Platform makes none yet; a key vault, when it comes, gets its endpoint in
  `privatelink.vaultcore.azure.net` and its public access from here.

The landing zones' own resources aren't covered: the ALZ policies on `corp` deny their public endpoints and register
their private endpoints' names in platform's zones.

```yaml
# config/customer.yaml
network:
  address_space: 10.42.0.0/16
  regions:
    swedencentral:
      management: 10.42.4.0/24     # the management network: needed for the subnet below
github:
  runner_labels: [self-hosted, linux]
private_networking:
  private_endpoints: true
  public_network_access: false
```

```hcl
# platform/tfvars/prod/platform.tfvars
platform_network_subnets = {
  "swedencentral/management" = { private_endpoints = "10.42.4.0/26" }
}
```

- **The subnet** is always the one called `private_endpoints` in the management network of the resource's region:
  `snet-private-endpoints-management-<suffix>`. Nothing in `customer.yaml` names it. You add it by hand, in
  `platform_network_subnets`, because it needs room in the management network's range and that is a decision to make
  on purpose. It holds one address for each endpoint, and each resource has one endpoint.
- **Why the management network:** it is peered with the hub only, so a landing zone, the runners' included, reaches the
  endpoints through the hub's firewall, with a rule that allows port 443. Not the hub: a landing zone reaches the hub's
  own subnets straight over its peering, past the firewall.
- **Which region's:** each endpoint goes in its own resource's region, never another region's. The state accounts,
  launchpad's and the landing zones', are in `primary_region` (launchpad's in `launchpad.location` when that is set);
  platform's services are in theirs. A region with such a resource needs a management network with the subnet, and the
  plans stop until it has one.
- **How it's found:** platform builds the subnet from its own settings. Launchpad and vending look in the management
  subscription for a `vnet-management-*` network in the region with a `snet-private-endpoints-management-*` subnet.
- **The names** go in platform's Private Link zones, such as `privatelink.blob.core.windows.net`, which are linked to
  the hubs; or in those of another resource group, `private_dns_zones_resource_group_id`. The runners must resolve
  through the hub: their network's DNS server is the hub's DNS resolver (platform's `dns_resolver`), or the zones are
  linked to their network.
- **Vending's rights:** launchpad gives `vending-apply` a custom role, `<prefix> state private endpoints`, on the
  subnet in `primary_region` and on the blob zone: to put endpoints in the one and their names in the other. Vending's plan stops until it has it.

**Turning it on, in this order:**
1. Self-hosted runners that reach the subnet and resolve through the hub, available to this repo and to the landing
   zone repos (an organization runner group that allows them). They live in a landing zone of their own. Set
   `github.runner_labels`, and push: launchpad sets `RUNS_ON`. From then on every workflow runs on them, everything
   still public.
2. The management network's range (`network.regions.<region>.management`) and its `private_endpoints` subnet
   (`platform_network_subnets`). Apply platform.
3. `private_endpoints: true`. Launchpad makes its account's endpoint and gives vending its role; then run vending (its
   plan stops until launchpad has applied), which makes one for each landing zone's account, and platform, which makes
   its services'.
4. Check that a runner resolves `<account>.blob.core.windows.net` to the endpoint's private address
   (`nslookup st<prefix>launchpadprod.blob.core.windows.net`).
5. `public_network_access: false`. Launchpad and platform refuse it while their endpoints aren't there and approved,
   and all three refuse it while `github.runner_labels` names only GitHub's hosted runners.

**Afterwards:** nothing outside the network reaches the state: not the portal's storage browser, not a laptop.
`prepare.sh` still runs, and leaves the state alone. Turning public access back on is `public_network_access: true`,
from a runner; with the runners gone, by hand in the portal (the account's Networking).

## `landingzones/<workload>/<workload>-<env>.yaml`

- **One folder per workload**, which vending turns into one repo, `[<prefix>-]<workload>-<suffix>` (`customer.yaml`).
- **One file per environment.** The environment's name is the file name without `<workload>-`. A file whose name
  doesn't start with its folder's name is refused.
- **One optional file for the repo's people**, `<workload>-github-users.yaml` (below).
- **Each file is one landing zone** (`design.md`, section 4, lists what vending makes for it).

```yaml
subscription_id: 00000000-0000-0000-0000-000000000000
owner: app1-lead@contoso.com
archetype: corp
region: swedencentral
network:
  address_space: 10.42.16.0/24
  subnets:
    app:
      address_prefix: 10.42.16.0/25
      routes:
        onprem: { address_prefix: 10.10.0.0/16, next_hop: firewall }
    private_endpoints:
      address_prefix: 10.42.16.128/26
internet_access: true
firewall:
  application:
    github: { fqdns: [github.com, "*.github.com"], protocols: ["Https:443"] }
  network:
    sql: { to: [10.10.0.0/24], ports: ["1433"], protocols: [TCP] }
rbac_entra_groups:
  owner: [app1-lead@contoso.com]
  reader: [app1-developer@contoso.com]
github:
  reviewers: { teams: [app1-leads], users: [] }
```

| Key | Required | Meaning |
|---|---|---|
| `subscription_id` | yes | The landing zone's subscription. The customer makes it under their own billing, and a person moves it into `<top>-unused-subscriptions` before the file is merged. Vending moves it into the archetype's management group. Vending never creates or cancels a subscription |
| `rename_subscription` | no | true: vending renames the subscription to `lz-<workload>-<env>`. false: it keeps its own. Default true. Vending tags it either way, keeping the customer's own tags |
| `owner` | yes | A user's UPN: the `Owner` tag, and the owner of the landing zone's Entra groups |
| `archetype` | yes | `corp`, `online` or `sandbox`: the management group, and so the policies. A sandbox is isolated: no peering, no route tables, no firewall rules |
| `region` | yes | One of the platform's hubs (`platform/tfvars/prod/`: `hubs`) |
| `network.address_space` | yes, except sandbox | The spoke's range. It must be inside its region's part of `customer.yaml`'s `network`, and overlap neither the hub, the management and identity networks, nor another landing zone |
| `network.subnets.<key>.address_prefix` | yes | Inside the address space. The key names the subnet (`snet-<key>-<workload>-<env>`), its NSG and its route table |
| `network.subnets.<key>.routes` | no | Extra routes for this subnet, by name: `address_prefix`, and `next_hop` (`firewall`, `Internet`, `VirtualNetworkGateway`, or an IP). The default route to the firewall is always there |
| `internet_access` | no | HTTP and HTTPS to any name, through the hub's firewall. Default true |
| `firewall.application`, `firewall.network` | no | This landing zone's own rules, by name, as the platform's `firewall_rules` but without `from`: the source is always the address space |
| `rbac_entra_groups` | no | The landing zone's own Entra groups (below) |
| `github.reviewers` | no | `teams` (slugs) and `users` (logins) who approve this environment's applies. Default: the `owners` in `<workload>-github-users.yaml` |
| `github.apply_on_push` | no | false: a push to `main` only plans this environment, and it applies when someone runs its workflow by hand with `apply`. Default true: a push plans and applies |
| `state.storage_account` | no | The state account's name, when the standard one (`st<prefix><workload><env>`) is too long. Azure checks it |
| `order` | no | A number: where this environment runs in the all-environments workflow. Default: dev, test, qa, stage, prod, then the rest by name |
| `decommission` | no | true: vending takes the landing zone away and moves the subscription into `<top>-decommissioned`, keeping the state account. Only then may the file be deleted |

**`rbac_entra_groups`**: the landing zone's own Entra groups, made by vending when the landing zone is made.
- **Each key listed makes one group** named `grp-<prefix>-<workload>-<env>-<key>`. The group gets the built-in role of
  the same name on the landing zone's subscription. A key left out, or commented out, makes no group, and taking a key
  out deletes its group.
- **The keys:** `owner` (Owner), `contributor` (Contributor) and `reader` (Reader). Any other key is refused.
- **Under each key, its members:** users by UPN, or groups and service principals by object ID. An empty list makes
  the group with no members.
- **Owners of each group:** the landing zone's `owner`, and vending's apply identity, which created it and keeps it.

## `landingzones/<workload>/<workload>-github-users.yaml`

Who works in the workload's repo: vending adds them to it directly, as collaborators. Optional: without it, the repo
has no collaborators of its own, and only what the organization gives everyone.

```yaml
owners: [octocat]
contributors: [hubot, monalisa]
```

| Key | Meaning |
|---|---|
| `owners` | GitHub logins with maintain on the repo. They may merge a pull request without the review. When an environment names no `github.reviewers`, they approve its applies |
| `contributors` | GitHub logins with write on the repo |

Collaborators, not teams: making teams would need the deploy App to have write on the organization's members, which
reaches every team, and so every repo, in the organization.

**The repo, as vending makes it:**
- **Visibility:** internal on GitHub Enterprise (`github.plan: enterprise`), so every member of the enterprise can read
  it; private on GitHub Team.
- **`main`** takes changes only through pull requests: no direct pushes, no force pushes, no deletion. A pull request
  needs one approval from someone other than the author and the last pusher; only approvals from people with write
  count. Maintainers (`owners`) may merge without it. Vending's App may write to `main` directly: it writes the caller workflows.

See `landingzones/app1/` for an example.
