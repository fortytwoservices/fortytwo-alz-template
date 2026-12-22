# Launchpad: setup and first deployment

> **Synced from Fortytwo: don't edit this file in a customer repo.** It comes with each Fortytwo ALZ release,
> through the sync's pull request. The "Fortytwo synced files integrity check" fails when it differs from the
> release, and the next sync would replace it. Put your own documentation in other files in `docs/`.

Done once per customer. Three things by hand, then the pipeline takes over:

1. **The repo.** Create it, copy Fortytwo's repo into it, and push.
2. **The GitHub Apps.** GitHub only lets a person create an App, in the browser. Fortytwo's repo is public, so the
   sync needs no access from Fortytwo.
3. **`launchpad/prepare.sh`.** It asks for the customer's values, makes what launchpad needs before it can run, and
   writes `config/customer.yaml`.

Pushing `config/customer.yaml` to `main` then starts launchpad's first run. It imports what the script made
(`import` blocks), sets up the rest of this repo, and builds everything platform and vending need.

Fortytwo never touches billing. The customer creates subscriptions under their own agreement (see "Subscriptions"
below).

## What launchpad creates

The permissions below follow from this scope (draft assumptions, to confirm).

**In this repo (the platform repo), which launchpad doesn't create but sets up and then keeps as set:**
- the environments `launchpad-plan` and `launchpad-apply` (made by `prepare.sh`, imported), with their reviewers and
  variables;
- the environments `platform-plan`, `platform-apply`, `vending-plan` and `vending-apply`, with their reviewers,
  branch rules, variables and `TFPLAN_PASSPHRASE`;
- a ruleset on `main`: pull requests only, approved by someone other than the author when `github.require_approval` is true; the "Fortytwo synced files integrity check" workflow's job, "Fortytwo files unchanged";
  no force push or deletion;
- Actions access, so the landing zone repos in the organization can call `_tf-plan.yml` and `_tf-apply.yml`;
- the repository variable `LAUNCHPAD_READY`. Platform and vending wait for it, so they don't run before launchpad has
  set them up.

**In Azure:**
- the managed identities for platform, plan and apply, and federated credentials for platform's and vending's
  identities, each trusting its own GitHub environment. The vending identities themselves are made by `prepare.sh`
  and imported;
- the role assignments those identities need (the list at the end);
- a state container each for platform and vending, in launchpad's state account, each with an empty state to start
  from (see "Empty states" below).

**Imported on the first run** (`launchpad/imports.tf`): what `prepare.sh` made, except the top management group,
launchpad's own role assignments, the vending identities' Graph permissions, launchpad-apply's branch rule and
launchpad's `TFPLAN_PASSPHRASE`. Launchpad never manages those.

**Not launchpad:**
- the repo itself;
- the top management group, and moving the platform subscriptions into it (`prepare.sh`, with a person's rights), so
  no automation ever needs rights above that group;
- moving landing zone subscriptions into `<top>-unused-subscriptions` (by hand: see "Subscriptions");
- billing, of any kind.

## Permissions of the launchpad identities

| Identity | Where | Permission | Why |
|---|---|---|---|
| `id-<prefix>-launchpad-apply` | Top management group `<top>` | Owner | Creates the resource groups, identities and state containers in the platform subscriptions. Assigns roles, including Owner, to the platform and vending identities anywhere below the top group. |
| | The state account | Storage Blob Data Contributor | Reads and writes its own state, and writes platform's and vending's first, empty states. Owner doesn't include blob data access. |
| | GitHub, through the customer's deploy App | Repository: Administration (write), Environments (write), Variables (write), Secrets (write), Actions (read), Metadata (read). Organization: Members (read) | Sets up this repo: the environments with their branch rules, reviewers, variables and secrets; the rulesets; Actions access; `LAUNCHPAD_READY`. Reads teams in order to name reviewers. |
| | Microsoft Graph | None | Managed identities are Azure resources, not app registrations. |
| `id-<prefix>-launchpad-plan` | Top management group `<top>` | Reader | Plans against everything launchpad manages. |
| | Its state container, `launchpad` | Storage Blob Data Reader | Reads the state. The plan runs with `-lock=false`. |
| | GitHub, through the same App | The same App, with a read-only token (`permissions:` on the token step) | Reads the environments, variables, secrets' names, ruleset and teams for the plan. |

`launchpad-apply` is the most powerful identity in the setup: Owner of the whole hierarchy. Its GitHub environment
must allow `main` only and require a reviewer.

Vending uses the same deploy App to make the landing zone repos. It also needs, on top of the table above:

| Permission | Level | Why |
|---|---|---|
| Repository: Contents | Read and write | Writes the starter files and the caller workflows into a new repo |
| Repository: Workflows | Read and write | The same, for the files under `.github/workflows/` |
| Repository: Actions | Read and write | Sets each repo's OIDC subject template, so the landing zone's identities trust only the platform's workflows |

Organization: Members stays **read**: it finds the teams named as apply reviewers. Vending adds people to a landing zone
repo as collaborators, not through teams, so the App can't change any team, and through one any other repo.

Keep the App on **selected repositories**: the platform repo and the landing zone repos. On all of them it could
administer every repo in the organization. A repo the App creates is added to its selection. Give the App all of these permissions when you create it.

**Vending's Graph permissions**, granted by `prepare.sh` with a person's rights, never by launchpad. The vending
identities are made by the script for this, so they have these rights from the start, and launchpad imports them.

| Graph permission | To | Why |
|---|---|---|
| `Group.Create` | `id-<prefix>-vending-apply` | Makes the landing zones' Entra groups, and changes and deletes only the ones it made and owns |
| `User.Read.All` | `id-<prefix>-vending-apply` | Makes groups with users as owners and members: the azuread provider documents this, not `User.ReadBasic.All` |
| `GroupMember.Read.All` | `id-<prefix>-vending-apply` | Reads a group's owners and members back after making or changing it. Without it the apply makes the group, then fails |
| `User.ReadBasic.All` | `id-<prefix>-vending-plan` | Finds members and owners by UPN |
| `Group.Read.All` | `id-<prefix>-vending-plan` | The plan reads the groups and their members |

A member given by object ID may be a user or a group. A service principal as owner or member would also need
`Application.Read.All`; vending doesn't ask for it.

Why not launchpad: to grant Graph permissions it would need `AppRoleAssignment.ReadWrite.All`, which lets it grant
itself anything in Entra, Global Administrator included.

## Step by step

**You need:**
- the customer's tenant, with subscriptions for management, connectivity and (optional) identity, made under the
  customer's own billing;
- a Global Administrator who is Owner of those subscriptions, for step 3;
- an owner of the customer's GitHub organization, for steps 1 and 2;
- `az`, `gh`, `git` and `openssl` installed locally.

**1. Create the repo and copy Fortytwo's into it.**
```bash
gh repo create <org>/<repo> --private
gh release download vX.Y.Z --repo fortytwoservices/fortytwo-alz-template --archive tar.gz
gh release download vX.Y.Z --repo fortytwoservices/fortytwo-alz-template --pattern 'release-vX.Y.Z.json'
mkdir <repo> && tar -xzf fortytwo-alz-template-X.Y.Z.tar.gz --strip-components 1 -C <repo>
mkdir -p <repo>/.fortytwo && mv release-vX.Y.Z.json <repo>/.fortytwo/release.json
cd <repo>
# Fortytwo's own files: its release workflow and configuration, and its example landing zones.
rm -rf .github/workflows/release.yml .github/config/release-please*.json CHANGELOG.md landingzones/*
# In .github/dependabot.yml, delete the entries under "Fortytwo's source repo only".
git init -b main && git add . && git commit -m "chore: Fortytwo ALZ vX.Y.Z"
git remote add origin https://github.com/<org>/<repo>.git && git push -u origin main
```
- **No history** is copied from Fortytwo's repo.
- **`.fortytwo/release.json`** records the release and the SHA-256 of every file a release replaces. The workflow
  "Fortytwo synced files integrity check" checks them on every pull request.
- **Nothing deploys yet.** The Launchpad workflow waits for the deploy App (`GH_APP_CLIENT_ID`), which step 3 sets.

**2. The GitHub Apps.**

Create two Apps in the customer's organization (Settings, Developer settings, GitHub Apps). `prepare.sh` (step 3)
shows each App's settings and permissions before it asks for it. For each:
- no webhook;
- installable on this account only;
- once created, install it, then generate and download a private key (`.pem`).

The two Apps:
- **The deploy App**, for launchpad and vending, with the permissions in the tables above. Install it on **only select
  repositories**: this repo. The landing zone repos vending makes join the selection.
- **The sync App**: Contents, Pull requests and Workflows (write). Install it on this repo only.

**3. Run `launchpad/prepare.sh`** from the repo's root. Try it with `--dry-run` first: it asks the same questions and
shows what it would do, without changing anything.
```bash
az login --tenant <tenant-id>
gh auth login
launchpad/prepare.sh --dry-run
launchpad/prepare.sh
```
It asks for the customer's name and prefix, the tenant, region and the top management group's ID (not its display
name), the platform subscriptions,
the GitHub repo and reviewers, and the two Apps' client IDs and key files. Then:

| | What it makes | Rights it uses |
|---|---|---|
| 1 | The top management group, and the platform subscriptions moved into it | Creating a group under the tenant root; Owner on the subscriptions |
| 2 | Microsoft.ManagedIdentity and Microsoft.Storage registered in management, launchpad's resource group, state account (Entra ID only, versions, 30 days of soft delete), its `launchpad` container and an empty `launchpad.tfstate` in it | Owner on management. For the empty state, the script gives you Storage Blob Data Contributor on the container, and removes it again |
| 3 | The identities `id-<prefix>-launchpad-plan`, `-launchpad-apply`, `-vending-plan` and `-vending-apply`, and launchpad's federated credentials, on GitHub's immutable subject | The same |
| 4 | Launchpad's roles (the permissions table above) | Owner on the top group |
| 5 | Vending's Graph permissions | Global Administrator or Privileged Role Administrator |
| 6 | The two Apps' repository variables and secrets; the repo deletes a merged pull request's branch; the environments `launchpad-plan` and `launchpad-apply` (main only, you as reviewer until launchpad sets them from `customer.yaml`), their variables and `TFPLAN_PASSPHRASE` | Admin of the repo |
| 7 | `config/customer.yaml`, from your answers, and platform's management group IDs in `platform/lib/architecture_definitions/`: your top group, and below it `<top>-platform`, `<top>-landing-zones` and so on. If either has changed, you see the difference first | — |

- **The state account's name** must be free in all of Azure. It is checked when you give it, in management. If
  Microsoft.Storage isn't registered there yet, as in a new subscription, step 2 registers it and checks the name
  then: if the name is taken, the script stops, and you run it again with another.
- **Safe to run again:** what exists is kept, so after a failure, fix the cause and run it again.
- **If creating the management group is refused:** the tenant may require rights at its root for that. As Global
  Administrator, turn on "Access management for Azure resources" (Entra ID, Properties), sign in again, and run the
  script again. Turn it off afterwards.

**4. Commit `config/customer.yaml` and `platform/lib/architecture_definitions/`, and push them to `main`.** Set
platform's own settings in `platform/tfvars/prod/platform.tfvars` too: the hubs, the allowed regions and the security
contact. The hubs' addresses come from `customer.yaml`'s `network`, which the script asked for. That starts the
first launchpad run.
1. The workflow Launchpad (`launchpad.yml`) plans in `launchpad-plan`, then applies in `launchpad-apply`: on GitHub
   Enterprise once a reviewer approves, on GitHub Team straight away. With `github.apply_on_push` false, it only
   plans: run it by hand with `apply` ([workflows.md](workflows.md#applying)). Platform and vending don't run yet:
   they wait for `LAUNCHPAD_READY`.
2. The plan should show imports for what the script made. Everything else is new: this repo's setup, and the
   identities, state, role assignments and GitHub environments for platform and vending.
3. Approve the apply, or start it. From then on, `main` changes only through pull requests.

**5. Check.**
- The repo now has the `platform-plan`, `platform-apply`, `vending-plan` and `vending-apply` environments, each with
  its variables, and the repository variable `LAUNCHPAD_READY`.
- Platform's first run comes next: run the Platform workflow by hand (`apply`), then Vending.

## Subscriptions

Fortytwo never touches billing, and nothing in the setup creates a subscription.

- **Platform subscriptions** (management, connectivity, identity): the customer makes them. `prepare.sh` moves them
  into the top group, and platform places them in its own management groups.
- **Landing zone subscriptions:** the customer makes one for each landing zone, under their own agreement. A person
  moves it into `<top>-unused-subscriptions` by hand, and names it in the landing zone's file (`subscription_id`).
  Vending then moves it into the landing zone's management group, by its archetype. Moving it out of
  `<top>-unused-subscriptions` stays inside the top group, so no pipeline needs rights above it.

## Roles that launchpad grants

| Identity | Scope | Role |
|---|---|---|
| `platform-plan` | Top management group | Reader |
| `platform-apply` | Top management group | Owner |
| `vending-plan` | Top management group | Reader |
| `vending-apply` | Top management group | Reader |
| `vending-apply` | Connectivity subscription | `<prefix> landing zone network` (custom): peer the spokes with the hubs, and write the firewall policies' rule collection groups; nothing else |
| `vending-apply` | `rg-landingzone-identities-<prefix>-prod` (the landing zones' identities) | Contributor |
| `vending-apply` | `rg-landingzone-state-<prefix>-prod` (the landing zones' state accounts) | Contributor; Storage Blob Data Contributor (to write each landing zone's first, empty state); Role Based Access Control Administrator, limited to assigning the two Storage Blob Data roles |
| `vending-apply` | With `private_networking.private_endpoints`: the subnet `private_endpoints` of the management network in `primary_region`, and the zone `privatelink.blob.core.windows.net` | `<prefix> state private endpoints` (custom): put a private endpoint in the subnet and its name in the zone; nothing else |
| `<root>-plan` | Its root's state container | Storage Blob Data Reader |
| `<root>-apply` | Its root's state container | Storage Blob Data Contributor |

Vending's rights on the landing zone management groups and on `<top>-unused-subscriptions` (to move a landing zone's
subscription into place and build in it) come from platform, which creates those groups.

## Empty states

A plan runs as the plan identity, which may only read the state. But Terraform's Azure backend writes an empty state
the first time it meets a key, even with `-lock=false`, so a first plan would fail. So whoever makes a state container
also writes its first, empty state:

| State | Written by |
|---|---|
| `launchpad/launchpad.tfstate` | `prepare.sh`, as you |
| `platform/platform.tfstate`, `vending/vending.tfstate` | launchpad's apply, as `launchpad-apply` (`_tf-apply.yml`, `seed_states`) |
| Each landing zone environment's | vending's apply (not built yet) |

A state that exists is never touched.
