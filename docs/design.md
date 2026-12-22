# Fortytwo ALZ product: design (working draft)

> **Synced from Fortytwo: don't edit this file in a customer repo.** It comes with each Fortytwo ALZ release,
> through the sync's pull request. The "Fortytwo synced files integrity check" fails when it differs from the
> release, and the next sync would replace it. Put your own documentation in other files in `docs/`.

Status: agreed in design discussion 2026-12-07/08. Platform and vending were built and tested in
`fortytwo-alz-internal-development`, Fortytwo's own tenant, then moved here. Vending is developed here from then on,
and reaches internal-development through the sync like any customer.
Research behind it: "Replicating landing zone IaC to customers" (Fortytwo's internal research report, 2026-12-07).

## 1. Distribution model

- **One repo is the product source**, `fortytwo-alz-template`. It is public: customers read its releases without
  any access from Fortytwo. Customer zero is `fortytwo-alz-internal-development`, a repo set up like a customer's,
  deployed in Fortytwo's internal test tenant.
- **Onboarding:** the repo is copied once into a new repo in the customer's GitHub org.
- **Updates are pulled by the customer, never pushed by Fortytwo.** `sync.yml` runs in the customer's repo, on a
  schedule or by hand. It reads Fortytwo's public releases with the customer's own sync App, and opens a pull request
  with the new release.
  Fortytwo holds no write access to any customer. A compromised Fortytwo GitHub can publish a bad release but
  cannot reach into customer orgs; the customer's PR review, plan, and optional delay are the guard.
- **What is synced:** `.github/workflows/`, `.github/config/`, `launchpad/`, `vending/` (except its `naming.tf`),
  `templates/` (the landing zone template) and Fortytwo's four docs (`docs/configuration.md`, `design.md`, `launchpad-setup.md`, `workflows.md`),
  so the docs always describe the release the customer runs. They are listed by name: the customer adds its own
  docs as other files in `docs/`. Everything else is a one-time copy at onboarding and belongs to the customer
  afterwards.
- **The landing zone template's sync can be turned off** (`customer.yaml`: `fortytwo.sync_templates: false`), for a
  customer who makes its own template. The sync then leaves `templates/` as it is, and the integrity check doesn't
  check it.
- **Module updates come from Dependabot** in the customer repo, which bumps the module refs in `platform/`.
  `vending/`'s modules and providers come with Fortytwo's releases.
- **Vending is synced, platform isn't.** Vending's code is the product: it reads `config/` and `landingzones/`, and
  changes together with the workflows, `templates/` and `launchpad/`. Platform is the customer's landing zone: its
  settings in `platform/tfvars/`, its policy overrides in `platform/lib/`, and its own code beside Fortytwo's
  modules. A file the customer adds in `vending/` stays theirs: the sync replaces only the files a release listed.
- **Credentials:** a sync App owned by the customer, created in their org at onboarding and installed on their repo
  only. `GITHUB_TOKEN` cannot push changes under `.github/workflows/`, and pull requests it opens trigger no
  workflows. Fortytwo never holds the App's key.

## 2. Customer platform repo layout

```
.github/workflows/                 synced     launchpad.yml, platform.yml, vending.yml, sync.yml, fortytwo-files.yml, _tf-plan.yml, _tf-apply.yml
launchpad/                         synced     root; own state in its own state account
config/customer.yaml               one-time   tenant, subscriptions, regions, naming, GitHub org
landingzones/<workload>/<workload>-<env>.yaml   one-time (examples), then customer
platform/                          one-time   root: calls Fortytwo connectivity/management/identity modules, plus customer code beside them
vending/                           synced     root: reads landingzones/ (naming.tf is one-time, as platform's)
.github/dependabot.yml             one-time   bumps platform/'s module refs
.fortytwo/release.json             synced     product release and a hash of every synced file
```

- **Reusable workflows** must sit directly in `.github/workflows/`, because GitHub reads no subfolders. They are
  named with a `_` prefix.
- **Two levels only.** Level 1 is the customer repo's roots plus the customer's own `.tf` files. Level 2 is the
  versioned Fortytwo modules. There are no wrapper module repos.
- **Module outputs are a contract.** Customer code references them. Removing or renaming an output, or deleting a
  `moved` block, is a breaking change.
- **`config/customer.yaml`** is read by all three roots (`yamldecode`) and passed to the modules as a typed
  variable. New keys must be `optional()` with a default; a new required key makes a breaking release.

## 3. Roots and state

| Root | State | Notes |
|---|---|---|
| launchpad | own account | Bootstrapped by hand (`launchpad-setup.md`): the platform repo, copied from Fortytwo's; the launchpad identities with federated credentials; its state account; the two GitHub Apps; the `launchpad-plan` and `launchpad-apply` environments. Its first apply imports what it should own (`import` blocks). Then it sets up the rest of this repo and creates the identities, state and GitHub environments for platform and vending. |
| platform | own | Governance, management, connectivity, the platform networks and the firewall rules in one root. Its settings are in `platform/tfvars/prod/`. |
| vending | own | Reads the same `landingzones/` files as platform. |

Each root has one caller workflow (`launchpad.yml`, `platform.yml`, `vending.yml`). All three use the reusable
`_tf-*` workflows.

**Platform's settings are environment settings,** in `platform/tfvars/prod/` (`platform.yml` loads every file
there): allowed regions, the security contact, the workspace, the hubs, the firewall and its SKU, Bastion,
the gateways, DNS. Platform has only prod, and `prod` is part of its names. Another environment later is another
folder, plus its GitHub environments. `config/customer.yaml` keeps what all roots share.

**Landing zone state lives in the management subscription,** away from the workloads and from platform's and
vending's own state. Launchpad makes a resource group for it, `rg-landingzone-state-<prefix>-prod`. Vending makes one
storage account there for each landing zone (each `landingzones/<workload>/<workload>-<env>.yaml`), holding that
landing zone's one state file, and gives the landing zone's identities their data roles on it. The account's name is the standard one, or a shorter one the landing zone's YAML gives when the
standard name is too long: Azure checks the name, Terraform doesn't.

**State accounts, and platform's services, can be private,** once the workflows run on self-hosted runners in the
customer's network (`customer.yaml`: `github.runner_labels`, `private_networking`; `configuration.md`, "Private
networking"). Each gets a private endpoint in a subnet the customer names, its name in platform's Private Link zone,
and then no public access. Two steps, because an apply that cut off public access before the runners reached the
endpoint would lose its own state: endpoints first, public access off once they work. Launchpad does its own account
and gives vending the right to do each landing zone's; platform does each service it makes with a public endpoint
(`platform/private-endpoints.tf`), none yet.

### Naming

Names are written out in each resource: `<abbreviation>-<purpose>-<suffix>`, for example `rg-management-42-prod`.
There is no naming module.
- `naming.tf` (one-time, in platform and vending alike: the sync leaves `vending/naming.tf` out) holds the suffixes: `suffix` (`<prefix>-<env>`, `42-prod`)
  and `suffix_region` (`42-prod-swc`, for each region in `region_code`). `name_suffix` picks one, from
  `customer.yaml`'s `naming.region_in_names`: true for a customer in more than one region. That is decided when the
  project starts, because changing it renames everything.
- A customer whose convention differs gets different suffixes in `naming.tf`. Resource definitions stay the same.
- A name that allows no hyphens drops them where it is set: `replace("st-...-${local.name_suffix[...]}", "-", "")`.
- Vending finds platform's resources by name, so both `naming.tf` files must agree.
- **Landing zones** follow the same convention, with `<workload>-<env>` as the suffix (`app1-dev`, `app1-dev-swc`), no
  prefix. Vending makes the suffixes and passes them in `LANDINGZONE`; the landing zone repo's `naming.tf` picks one
  the same way (`local.name_suffix[region]`).
- Launchpad keeps its own names (`rg-42-launchpad`, `id-42-platform-apply`).

## 4. Landing zones

```
landingzones/
  app1/
    app1-dev.yaml
    app1-prod.yaml
```

- The folder name is the workload. It produces one landing zone repo, `[<prefix>-]app1-infrastructure`.
- The environment name is the file name without the folder prefix. A file whose prefix doesn't match its
  folder is refused.
- **Vending creates and manages everything that belongs to a landing zone.** It never creates subscriptions: the
  customer makes them under their own billing, and a person moves each into `<top>-unused-subscriptions` and names it
  in the file (`subscription_id`).

| What | Where | Name (`app1-dev`) |
|---|---|---|
| The subscription, moved into its archetype's management group (`corp`, `online`, `sandbox`); resource providers registered; tagged, and renamed unless `rename_subscription: false` | – | `lz-app1-dev` |
| The network's resource group, the VNet (DNS servers: the hub's resolver), the subnets | landing zone subscription | `rg-network-app1-dev`, `vnet-app1-dev`, `snet-app-app1-dev` |
| An NSG and a route table for each subnet | the same | `nsg-app-app1-dev`, `rt-app-app1-dev` |
| Peering with the region's hub, both ways | both | `peer-app1-dev-hub`, `peer-hub-app1-dev` |
| A rule collection in the hub's `landingzones` rule collection group | connectivity | `app1-dev` |
| The plan and apply identities, with federated credentials locked to the platform's workflows | management (`rg-landingzone-identities-<prefix>-prod`) | `id-app1-dev-plan`, `id-app1-dev-apply` |
| The state account: Entra ID only, versions and soft delete; one state file | management (`rg-landingzone-state-<prefix>-prod`) | `st<prefix>app1dev`, or `state.storage_account` |
| The Entra groups (`rbac_entra_groups`), each with its role on the subscription | Entra ID | `grp-<prefix>-app1-dev-owner` |
| The repo (once per workload), its collaborators (`<workload>-github-users.yaml`), its `main` ruleset, its caller workflows, `RUNS_ON` and OIDC subject template | GitHub | `app1-infrastructure` |
| The environments `app1-dev-plan` and `app1-dev-apply` (main only, reviewers), their variables and `TFPLAN_PASSPHRASE` | GitHub | – |

- **The identities and the state account live in the management subscription,** not the landing zone's: there, the
  landing zone's Owners could add a federated credential to the apply identity, and get round the lock to the
  platform's workflows. Launchpad makes their two resource groups, one for identities and one for state accounts:
  identities go when a landing zone is decommissioned, state accounts stay.
- **The landing zone's identities:** plan, Reader on its subscription and Storage Blob Data Reader on its state
  account. Apply, Contributor and Role Based Access Control Administrator on its subscription, the latter with a
  condition that forbids assigning Owner, User Access Administrator and Role Based Access Control Administrator; and
  Storage Blob Data Contributor on its state account.
- **Addresses are fixed in each file** (`network.address_space`, and each subnet's `address_prefix`). Vending's plan
  refuses an address space outside its region's part of the address space (`customer.yaml`'s `network`), one that
  overlaps another landing zone or the hub, and a subnet outside its address space.
- **Sandboxes** are isolated, as ALZ intends: no peering, no route tables, no firewall rules; the internet directly.
- **Taking a landing zone away is two steps.** First `decommission: true` in its file: vending removes the network,
  peering, firewall rules, identities, groups and GitHub environments, and moves the subscription into
  `<top>-decommissioned`. The state account stays. Only then may the file be deleted; vending refuses to delete a
  landing zone in one step. When a workload's last landing zone goes, its repo is archived, not deleted.
- **Private Link DNS:** in `corp`, ALZ's policy registers private endpoints in the central zones. `online` and
  `sandbox` get no registration and no rights on the central zones; that can be added later.
- **One state for all landing zones** (vending's). A broken file blocks the rest until it is fixed.
- **Built with** `Azure/avm-ptn-alz-sub-vending` (subscription placement, resource providers, network, peering) and
  `azapi` in the root (identities, state, firewall rules, roles), the `azuread` provider (groups) and `github`.

**Internet access.** Each landing zone's file has `internet_access`, optional, true by default.
- Every subnet has a route table of its own, so a route added later for one subnet never affects another. Each has
  a default route (`0.0.0.0/0`) to the hub's firewall, with gateway route propagation off, whatever
  `internet_access` says. Without it, traffic could leave the spoke without passing the firewall. A subnet's
  `routes` add to it.
- `internet_access: true` adds an application rule to the landing zone's rule collection: HTTP and HTTPS to any name,
  from the landing zone's address space. Other ports are rules of its own (`firewall:`).
- The platform's rules (`platform/tfvars/prod/`: Windows Update, Azure Monitor, Windows activation) apply to every
  landing zone, with or without internet access.

**The network is vending's code, not the landing zone's.** Vending manages the spoke network, the route tables, the
peering and the firewall rules; the landing zone repo's Terraform doesn't manage them. There are no custom
restrictions: the landing zone's Entra groups keep Owner, Contributor and Reader on the subscription. Who may change
the network by hand is decided by who gets which group; someone who shouldn't gets Reader, and changes go through
code. Without access to the platform repo, nobody changes the network through code.

**Firewall rules.** In each hub's policy, the platform has the rule collection group `platform` (priority 100). The
landing zones share one group, `landingzones` (priority 1000), with a rule collection for each landing zone, whose
source is always the landing zone's address space. One group, because a policy holds at most 90 rule collection
groups and a group up to 2 MB of rules. Azure takes one change to a policy at a time, so every group retries while
another is written.

## 5. Landing zone repo (`app1`)

```
terraform/
  *.tf                 generic: every resource in the landing zone, the same for all environments
  tfvars/
    dev/*.tfvars       every file in the folder is loaded for dev
    prod/*.tfvars
```

- **One codebase for every environment.** Values specific to an environment live in `terraform/tfvars/<env>/`,
  as tfvars only.
- **Every `*.tfvars` file in the environment's folder is passed with `-var-file`, in name order.** When two files
  set the same variable, the later one wins.
- **What triggers what:**
  - A change in `terraform/tfvars/<env>/` runs that environment's workflow only.
  - A change to the generic code (`terraform/` outside `tfvars/`, including `.terraform.lock.hcl`) runs the
    combined workflow, which calls each environment's workflow in order. Each environment must succeed before
    the next starts. The individual environment workflows don't trigger on their own.
  - A pull request that changes both must not run an environment twice. Handled in the workflows, which are based
    on the example workflows (section 8).
- **GitHub environments:**
  - `app1-dev-plan`: open to pull requests.
  - `app1-dev-apply`: `main` only, with reviewers.
  - The same pair for every other environment.
- **Federated credential subjects:** `...:environment:app1-dev-plan` → plan identity (Reader);
  `...:environment:app1-dev-apply` → apply identity.
- **Workflows, written by vending.** Callers live in the landing zone repo; the reusable `_tf-*` workflows are
  called from the customer's platform repo `@main` (same org; the platform repo allows access from the
  organization's repositories). No App and no copy: every landing zone runs the platform repo's current workflows,
  which change through the platform repo's sync pull request.
  - Vending manages the caller files from `templates/landingzone/.github/workflows/`, and writes them again when
    the template changes.
  - Vending sets `RUNS_ON` on each landing zone repo.
  - **The identities trust only the platform's workflows.** Vending sets each landing zone repo's OIDC subject to
    include `job_workflow_ref`, and the federated credentials match it: the plan identity only in
    `_tf-plan.yml@refs/heads/main` of the platform repo, the apply identity only in `_tf-apply.yml`. A workflow
    written in the landing zone repo can't sign in as them.
  - Change to `environments/<env>/` only: that environment's workflow plans or applies.
  - Change to shared code: one collective workflow runs every environment in promotion order. Each environment
    must succeed before the next starts. The individual environment workflows don't trigger.
  - Promotion order: dev, test, qa, stage, prod, then any other environment by name. A file's `order:` (a number)
    overrides it.

## 6. GitHub environment variables

Vending sets these on each landing zone environment, and launchpad sets them for the platform roots:

| Variable | Notes |
|---|---|
| `AZURE_TENANT_ID` | |
| `AZURE_SUBSCRIPTION_ID` | |
| `AZURE_CLIENT_ID` | The plan identity on `*-plan`, the apply identity on `*-apply` |
| `TFSTATE_RESOURCE_GROUP` | |
| `TFSTATE_STORAGE_ACCOUNT` | |
| `TFSTATE_CONTAINER` | |
| `TFSTATE_KEY` | |

The reusable workflows take only the root folder and the environment name as inputs. Everything else comes from
`vars.*`.

**What vending made, for the workload's Terraform.** On each landing zone environment (`-plan` and `-apply`), vending
also sets `LANDINGZONE`: one JSON variable with what the workload's code needs. It holds names, not IDs:
- the workload, environment, subscription and region;
- the name suffixes (`app1-dev`, and with the region for each region) and `region_in_names`;
- the names of the network's resource group, virtual network, and each subnet with its NSG and route table;
- the Entra groups;
- the tags.

`_tf-plan.yml` and `_tf-apply.yml` pass it as `TF_VAR_landingzone`, and the landing zone template declares it as a
typed object (`templates/landingzone/terraform/variables.tf`). New keys are added as `optional()`.
- **The template looks the network up by those names** (`network.tf`, data sources): the virtual network, subnets,
  NSGs and route tables, with their IDs, address ranges, DNS servers and routes, as `local.network`. Its values are
  always Azure's, even after vending changes the network. The plan identity reads its own subscription already.
- **`naming.tf`** gives `local.name_suffix[region]`, for names written like the platform's.

- **Why environment variables, not repository ones:** every environment has its own network.
- **Why one JSON value, not one variable per fact:** GitHub stores variable names in upper case, while Terraform
  matches `TF_VAR_` names exactly. One typed object also keeps the contract in a single place.
- **Vending writes only the caller workflows into the repo after it is made.** The Terraform is the team's own. A
  change to `LANDINGZONE` doesn't start a run by itself: the next run picks it up, or vending's apply can dispatch
  the repo's workflows.

## 7. Call home: deferred, design for it now

**Goal:** each customer deployment reports its status to Fortytwo, for a fleet dashboard and alerts.

**Planned shape:**

- **The report step.** `_tf-plan.yml` and `_tf-apply.yml` end with a step that requests a GitHub OIDC token with audience
  `https://status.fortytwo.io` and POSTs JSON to Fortytwo.
  - No secret is stored in the customer's repo.
  - Azure's federated credentials accept only the audience `api://AzureADTokenExchange`, so the token can't be
    used against the customer's Azure.
  - The step runs with `continue-on-error`.
- **Identity comes from the signed token claims:** `repository_owner_id` identifies the customer, plus
  `repository` and `job_workflow_sha`.
- **The payload:**
  - the release (from `.fortytwo/release.json`);
  - the root and the environment;
  - the modules and their versions (`terraform modules -json`);
  - the Terraform and provider versions;
  - the result (applied / no changes / failed);
  - whether drift was found;
  - whether any synced files were modified;
  - how long the sync pull request has been open.
- **Sent on every run on `main`, plus a daily scheduled run.** Silence is the main alarm.
- **The receiving side:** API Management with `validate-jwt` against GitHub's OIDC configuration, checking the
  audience and the allow-listed owner IDs. It forwards to the Logs Ingestion API (Log Analytics), and a
  Workbook or Grafana dashboard sits on top. It is all Terraform.
- **Alerts:**
  - no report for 3 days;
  - more than one release behind, or more than 30 days behind;
  - a sync pull request open longer than 14 days;
  - synced files modified;
  - the last apply failed.

**Keep in place now so this is easy later:**

- `id-token: write` on the deploy jobs;
- the final step of `_tf-plan.yml` and `_tf-apply.yml` (in place, disabled);
- `.fortytwo/release.json` in every repo;
- landing zone repos use the same reusable workflows, so they report too.

## 7b. Terraform content: modules

What each root calls. The `az-tf-mlz-*` modules are Fortytwo's own module repos in `fortytwoservices`, pinned by
git tag. The `Azure/avm-*` modules are Azure Verified Modules from the Terraform registry. The rest is written
directly with the providers, mostly `azapi_resource`.

| Root | Modules | Written directly |
|---|---|---|
| `launchpad/` | None | Identities, state, roles and resource groups (azapi); the repo's environments, variables, secrets and ruleset (GitHub provider) |
| `platform/` | `Azure/avm-ptn-alz/azurerm` 0.24.0: management groups and ALZ policies, from the ALZ library `platform/alz` 2026.10.0 with Fortytwo's additions in `platform/lib/`. `az-tf-mlz-management` v0.2.0: Log Analytics, the data collection rules and the identity the ALZ policies use. `az-tf-mlz-connectivity-hub` v0.1.0: each hub's VNet, firewall, gateways, bastion and DNS resolver | Private DNS zones (`dns.tf`), firewall rule collection groups (`firewall.tf`), the management and identity networks (`networks.tf`) |
| `vending/` | `Azure/avm-ptn-alz-sub-vending/azure` 0.4.0: subscription placement and tags, the spoke VNet, its NSGs and route tables, and the hub peering | Identities, state accounts, role assignments, the firewall rule collection group (azapi); Entra groups (azuread); the landing zone repos (GitHub provider) |
| Landing zone repo (`templates/landingzone/`) | None | The landing zone team's own code, with azapi, azurerm and azuread |

`az-tf-mlz-connectivity-hub` in turn calls Fortytwo's `az-tf-mlz-azure-firewall`, `-bastion`, `-dns-resolver`,
`-nat-gateway`, `-public-ip`, `-virtual-network-gateway` and `-interfaces`, and AVM's virtual network, Private Link
DNS zones, naming and regions modules. `az-tf-mlz-management` calls `az-tf-mlz-user-assigned-identity`.

The management and identity networks (`networks.tf`) are made with azapi directly, like the private DNS zones: a
network in each region whose range `customer.yaml`'s `network.regions` gives, peered with its hub both ways. So are
the subnets `platform_network_subnets` adds to a hub, as child resources of the hub module's network: the module leaves
the network's subnets out of the network itself, so a change to the network keeps them.

Names are written out in each resource, with the suffixes in `naming.tf` (section 3): no naming module and no
`azurecaf` provider. Platform and vending share a repo: vending finds platform's resources by name with data sources,
and never reads platform's state. The values a landing zone repo needs reach it as the GitHub environment variable
`LANDINGZONE` (section 6).

## 8. Workflows

Built from Fortytwo's example workflows: reusable plan and apply workflows; callers with a `workflow_dispatch`
plan/apply choice and a log level; one caller for each environment with path filters; a combined caller that
runs the environments in order; and the plan handed to the apply as a GPG-encrypted artifact, so the apply makes
exactly the reviewed changes. Details: `workflows.md`.

- **No `_tf-deploy.yml`.** A landing zone repo calls the platform repo's workflows, and a workflow called from another
  repo cannot reliably call its siblings with `./`. So each caller has its own plan and apply jobs, as the examples
  do, and calls `_tf-plan.yml` and `_tf-apply.yml` directly.
- **IDs come from GitHub environment variables**, not from inputs or secrets as in the examples. The callers pass
  only names and paths.
- **Dependabot pull requests are planned**; the examples skipped them.

## 9. Open items

- **Owner group:** standing Owner, or eligible through PIM (needs Entra ID P2), given that changes go through code.
- **GitHub Apps:** one App for sync (platform repo: contents, pull requests, workflows) and a separate one for
  vending (create repos, administration, environments, variables, workflow files), for least privilege.
- **Graph permissions** for vending's identities, granted by hand in setup, so launchpad needs no rights in Entra:
  apply `Group.Create` (and ownership of the groups it creates, rather than `Group.ReadWrite.All`) and
  `User.ReadBasic.All`; plan `Group.Read.All` and `User.ReadBasic.All`. The vending identities are made by hand for
  this, and launchpad imports them.
- **To verify on a test org:**
  - Dependabot pull requests can get an OIDC token and read `vars` for the plan;
  - Dependabot updates Terraform git `?ref=` tags as expected, and grouping works;
  - a plan environment can be used without creating deployment records.
