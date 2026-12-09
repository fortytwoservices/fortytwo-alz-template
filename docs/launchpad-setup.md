# Launchpad: manual setup and first deployment (draft)

This is done by hand once per customer, and holds only what launchpad needs to run.

1. **The repo.** Create it by hand and copy Fortytwo's repo into it.
2. **The prerequisites.** Make the launchpad identities, its state account, the GitHub Apps and the two launchpad
   environments.
3. **The first run.** Commit to `main`, and the Launchpad workflow runs.
4. **The handover.** Launchpad imports what it should own (`import` blocks), sets up the rest of this repo, and
   builds everything platform and vending need.

## What launchpad creates

The permissions below follow from this scope (draft assumptions, to confirm).

**In this repo (the platform repo), which launchpad doesn't create but sets up and then keeps as set:**
- the environments `launchpad-plan` and `launchpad-apply` (imported), with their reviewers and variables;
- the environments `platform-plan`, `platform-apply`, `vending-plan` and `vending-apply`, with their reviewers,
  branch rules, variables and `TFPLAN_PASSPHRASE`;
- a ruleset on `main`: pull requests only, with `github.required_approvals` approvals; the "Fortytwo files" check;
  no force push or deletion;
- Actions access, so the landing zone repos in the organization can call `_tf-plan.yml` and `_tf-apply.yml`;
- the repository variable `LAUNCHPAD_READY`. Platform and vending wait for it, so they don't run before launchpad has
  set them up.

**In Azure:**
- the managed identities for platform, plan and apply, and federated credentials for platform's and vending's
  identities, each trusting its own GitHub environment. The vending identities themselves are made by hand
  (step 5) and imported;
- the role assignments those identities need (the list at the end);
- a state container each for platform and vending, in launchpad's state account.

**Imported on the first run** (`launchpad/imports.tf`): launchpad's resource group, state account and container; its
two identities and their federated credentials; the two vending identities (made by hand for their Graph permissions,
step 5); and the environments `launchpad-plan` and `launchpad-apply` with their variables. Launchpad then gives the
vending identities their federated credentials and Azure roles, like platform's. Never managed by launchpad: its own
role assignments, the vending identities' Graph and billing roles (step 6), and launchpad-apply's branch rule and
launchpad's `TFPLAN_PASSPHRASE` (step 2).

**Not launchpad:**
- the repo itself, copied by hand;
- the top management group and moving the platform subscriptions into it. A person does that by hand in step 3, so
  no automation ever needs rights at the Tenant Root Group.

## Permissions of the launchpad identities

| Identity | Where | Permission | Why |
|---|---|---|---|
| `id-<prefix>-launchpad-apply` | Top management group `<prefix>` | Owner | Creates the resource groups, identities and state accounts in the platform subscriptions. Assigns roles, including Owner, to the platform and vending identities anywhere below the top group. |
| | Launchpad state account | Storage Blob Data Contributor | Reads and writes its own state. Owner doesn't include blob data access. |
| | GitHub, through the customer's deploy App | Repository: Administration (write), Environments (write), Variables (write), Secrets (write), Metadata (read). Organization: Members (read) | Sets up this repo: the environments with their branch rules, reviewers, variables and secrets; the rulesets; Actions access; `LAUNCHPAD_READY`. Reads teams in order to name reviewers. |
| | Microsoft Graph | None | Managed identities are Azure resources, not app registrations. |
| `id-<prefix>-launchpad-plan` | Top management group `<prefix>` | Reader | Plans against everything launchpad manages. |
| | Launchpad state account | Storage Blob Data Reader | Reads the state. The plan runs with `-lock=false`. |
| | GitHub, through the same App | The same App, with a read-only token (`permissions:` on the token step) | Reads the environments, variables, secrets' names, ruleset and teams for the plan. |

`launchpad-apply` is the most powerful identity in the setup: Owner of the whole hierarchy. Its GitHub
environment must allow `main` only and require a reviewer.

Vending uses the same deploy App to make the landing zone repos. It also needs Contents and Workflows (write), for the
files it writes into them. Give the App all of these permissions when you create it.

**Granted by hand in setup (step 6), never by launchpad.** The vending identities are made by hand for this (step 5),
so they have these rights from the start, and launchpad imports them.

| What | To | Who grants it | Why not launchpad |
|---|---|---|---|
| Graph app roles `Group.Create` (make the landing zones' groups and manage the ones it made) and `User.ReadBasic.All` (find members and owners by UPN) | `id-<prefix>-vending-apply` | Privileged Role Administrator (or the Global Administrator of step 3) | To grant Graph app roles, launchpad would need `AppRoleAssignment.ReadWrite.All`, which lets it grant itself anything in Entra, Global Administrator included. |
| Graph app roles `Group.Read.All` and `User.ReadBasic.All` | `id-<prefix>-vending-plan` | The same | The same. The plan reads the landing zones' groups and their members. |
| Subscription creator (EA: enrollment account; MCA: invoice section) | `id-<prefix>-vending-apply` | Billing owner | Billing roles sit outside Azure RBAC. |

## Step by step

**You need:**
- the customer's tenant, with subscriptions for management, connectivity and identity;
- a Global Administrator, for step 3 only;
- an owner of the customer's GitHub org;
- `az`, `gh` and `git` installed locally.

**1. Create the repo, empty.** Copying comes last (step 8): the push to `main` starts the Launchpad workflow, which
needs everything in steps 2 to 7.
```bash
gh repo create <org>/<repo> --private
```

**2. Set up GitHub.**
- In the customer's org, create two GitHub Apps and install both on the repo:
  - **the deploy App**, for launchpad and vending, with the permissions in the table above. Vending creates repos, so
    install it on all repositories, or add each new landing zone repo to it;
  - **the sync App**, on this repo: Contents, Pull requests and Workflows (write), and Attestations (read). While
    Fortytwo's repo isn't public, only a repo in Fortytwo's own organization can sync, with the sync App installed on
    `fortytwo-alz-template` too.
- Repository variable `GH_APP_CLIENT_ID` and repository secret `GH_APP_PRIVATE_KEY`, from the deploy App. They are
  repository settings, not environment ones, because launchpad and vending both use them.
- Repository variable `FORTYTWO_SYNC_APP_CLIENT_ID` and repository secret `FORTYTWO_SYNC_APP_PRIVATE_KEY`, from the
  sync App. Optionally `FORTYTWO_SYNC_DELAY_DAYS`, the days a release waits before the sync offers it.
- The environments `launchpad-plan` (any branch) and `launchpad-apply` (`main` only, and your own user as reviewer
  until launchpad sets the reviewers from `customer.yaml`), each with the secret `TFPLAN_PASSPHRASE`, the same random
  value on both:
  ```bash
  r=<org>/<repo>
  gh api -X PUT repos/$r/environments/launchpad-plan
  jq -n --argjson me "$(gh api user --jq .id)" '{deployment_branch_policy: {protected_branches: false,
    custom_branch_policies: true}, reviewers: [{type: "User", id: $me}]}' |
    gh api -X PUT repos/$r/environments/launchpad-apply --input -
  gh api -X POST repos/$r/environments/launchpad-apply/deployment-branch-policies -f name=main -f type=branch
  pass=$(openssl rand -base64 32)
  for e in launchpad-plan launchpad-apply; do gh secret set TFPLAN_PASSPHRASE -R $r -e $e -b "$pass"; done
  ```
  On GitHub Team, leave out `reviewers`: Team allows none on environments in private repos.

**3. Create the top management group** (Global Administrator, with access elevated to the Tenant Root Group).
```bash
az account management-group create --name <prefix> --display-name "<Customer>"
az account management-group subscription add --name <prefix> --subscription <management-sub-id>
# repeat for the connectivity and identity subscriptions
```
Afterwards, remove the elevated access.

**4. Create launchpad's resource group and state account** in the management subscription.
```bash
az group create -n rg-<prefix>-launchpad -l <region> --subscription <management-sub-id>
az storage account create -n st<prefix>launchpad -g rg-<prefix>-launchpad -l <region> --sku Standard_ZRS \
  --allow-shared-key-access false --min-tls-version TLS1_2 --allow-blob-public-access false
az storage account blob-service-properties update -n st<prefix>launchpad -g rg-<prefix>-launchpad \
  --enable-versioning true --enable-delete-retention true --delete-retention-days 30
az storage container create -n launchpad --account-name st<prefix>launchpad --auth-mode login
```

**5. Create the launchpad identities with their federated credentials, and the vending identities.** GitHub's subject
prefix for the repo (its immutable form, `repo:<org>@<org-id>/<repo>@<repo-id>`) comes from GitHub, and launchpad uses
the same form. The vending identities get no credential here: launchpad adds them.
```bash
prefix=$(gh api repos/<org>/<repo>/actions/oidc/customization/sub --jq .sub_claim_prefix)
for id in plan apply; do
  az identity create -n id-<prefix>-launchpad-$id -g rg-<prefix>-launchpad
  az identity federated-credential create -n github-launchpad-$id \
    --identity-name id-<prefix>-launchpad-$id -g rg-<prefix>-launchpad \
    --issuer https://token.actions.githubusercontent.com --audiences api://AzureADTokenExchange \
    --subject "$prefix:environment:launchpad-$id"
  az identity create -n id-<prefix>-vending-$id -g rg-<prefix>-launchpad
done
```
If the prefix isn't the `@<id>` form, turn on immutable subjects for the repo or org before going on.

**6. Give the identities their roles** (from the permissions table).
```bash
mg=/providers/Microsoft.Management/managementGroups/<prefix>
st=$(az storage account show -n st<prefix>launchpad -g rg-<prefix>-launchpad --query id -o tsv)
apply=$(az identity show -n id-<prefix>-launchpad-apply -g rg-<prefix>-launchpad --query principalId -o tsv)
plan=$(az identity show -n id-<prefix>-launchpad-plan -g rg-<prefix>-launchpad --query principalId -o tsv)
az role assignment create --assignee-object-id $apply --assignee-principal-type ServicePrincipal --role Owner --scope $mg
az role assignment create --assignee-object-id $apply --assignee-principal-type ServicePrincipal --role "Storage Blob Data Contributor" --scope $st
az role assignment create --assignee-object-id $plan  --assignee-principal-type ServicePrincipal --role Reader --scope $mg
az role assignment create --assignee-object-id $plan  --assignee-principal-type ServicePrincipal --role "Storage Blob Data Reader" --scope $st
```
Then the vending identities' Graph permissions, as a Privileged Role Administrator or the Global Administrator of
step 3:
```bash
graph=00000003-0000-0000-c000-000000000000
graph_sp=$(az ad sp show --id $graph --query id -o tsv)
grant() { # identity, Graph permission
  pid=$(az identity show -n id-<prefix>-$1 -g rg-<prefix>-launchpad --query principalId -o tsv)
  role=$(az ad sp show --id $graph --query "appRoles[?value=='$2'].id" -o tsv)
  az rest -m POST -u https://graph.microsoft.com/v1.0/servicePrincipals/$pid/appRoleAssignments \
    -b "{\"principalId\":\"$pid\",\"resourceId\":\"$graph_sp\",\"appRoleId\":\"$role\"}"
}
grant vending-apply Group.Create
grant vending-apply User.ReadBasic.All
grant vending-plan Group.Read.All
grant vending-plan User.ReadBasic.All
```
And the billing owner gives `id-<prefix>-vending-apply` the subscription creator role: on the EA enrollment account, or
the MCA invoice section (Cost Management + Billing, Access control).

**7. Set the GitHub environment variables** on `launchpad-plan` and `launchpad-apply`.
```bash
for id in plan apply; do
  e=launchpad-$id
  gh variable set -R <org>/<repo> AZURE_TENANT_ID         -e $e -b <tenant-id>
  gh variable set -R <org>/<repo> AZURE_SUBSCRIPTION_ID   -e $e -b <management-sub-id>
  gh variable set -R <org>/<repo> AZURE_CLIENT_ID         -e $e -b $(az identity show -n id-<prefix>-launchpad-$id -g rg-<prefix>-launchpad --query clientId -o tsv)
  gh variable set -R <org>/<repo> TFSTATE_RESOURCE_GROUP  -e $e -b rg-<prefix>-launchpad
  gh variable set -R <org>/<repo> TFSTATE_STORAGE_ACCOUNT -e $e -b st<prefix>launchpad
  gh variable set -R <org>/<repo> TFSTATE_CONTAINER       -e $e -b launchpad
  gh variable set -R <org>/<repo> TFSTATE_KEY             -e $e -b launchpad.tfstate
done
```
The workflows read everything from these variables: `docs/workflows.md` lists them.

**8. Copy the Fortytwo repo in, fill in `config/customer.yaml`, and push to `main`.**
```bash
gh release download vX.Y.Z --repo fortytwoservices/fortytwo-alz-template --archive tar.gz
gh release download vX.Y.Z --repo fortytwoservices/fortytwo-alz-template --pattern 'release-vX.Y.Z.json'
mkdir <repo> && tar -xzf fortytwo-alz-template-X.Y.Z.tar.gz --strip-components 1 -C <repo>
mkdir -p <repo>/.fortytwo && mv release-vX.Y.Z.json <repo>/.fortytwo/release.json
cd <repo>
# Fortytwo's own files: its release workflow and configuration, and its example landing zones.
rm -rf .github/workflows/release.yml .github/config/release-please*.json CHANGELOG.md landingzones/*
# In .github/dependabot.yml, delete the entries under "Fortytwo's source repo only".
# Fill in config/customer.yaml (docs/configuration.md): name, prefix, tenant_id, primary_region,
#   top_management_group, subscriptions, and github: organization, repository, reviewers.
git init -b main && git add . && git commit -m "chore: Fortytwo ALZ vX.Y.Z"
git remote add origin https://github.com/<org>/<repo>.git && git push -u origin main
```
- **No history** is copied from Fortytwo's repo.
- **`.fortytwo/release.json`** records the release and the SHA-256 of every file a release replaces. The workflow
  "Fortytwo files" checks them on every pull request.
- **There is no rule on `main` yet.** Launchpad makes it, so this first push goes straight in.

**9. The first launchpad run** starts with that push.
1. The workflow Launchpad (`launchpad.yml`) plans in `launchpad-plan`, then waits for a reviewer in
   `launchpad-apply`. Platform and vending don't run yet: they wait for `LAUNCHPAD_READY`.
2. The plan should show imports for what steps 2, 4, 5 and 7 made, the vending identities included. Everything else is new: this repo's setup, and
   the identities, state, role assignments and GitHub environments for platform and vending.
3. Approve the apply. From then on, `main` changes only through pull requests.

**10. Check.**
- Check that the repo now has the `platform-plan`, `platform-apply`, `vending-plan` and `vending-apply`
  environments, each with its variables, and the repository variable `LAUNCHPAD_READY`.
- Platform's first run comes next: run the Platform workflow by hand (`apply`), then Vending.

## Roles that launchpad grants

| Identity | Scope | Role |
|---|---|---|
| `platform-plan` | Top management group | Reader |
| `platform-apply` | Top management group | Owner |
| `vending-plan` | Top management group | Reader |
| `vending-apply` | Top management group | Reader |
| `vending-apply` | Connectivity subscription | `<prefix> hub peering` (custom): peer the spokes with the hubs, nothing else |
| `<root>-plan` | Its root's state container | Storage Blob Data Reader |
| `<root>-apply` | Its root's state container | Storage Blob Data Contributor |

Vending's rights on the landing zones management group (to create subscriptions under it and build in them) come from
platform, which creates that group.
