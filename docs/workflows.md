# Workflows

> **Synced from Fortytwo: don't edit this file in a customer repo.** It comes with each Fortytwo ALZ release,
> through the sync's pull request. The "Fortytwo synced files integrity check" fails when it differs from the
> release, and the next sync would replace it. Put your own documentation in other files in `docs/`.

Built from Fortytwo's example workflows: reusable plan and apply workflows, a caller for each root or environment,
and a combined caller that runs environments in order. Every action is pinned to a commit SHA.

## In this repo (the platform repo)

| Workflow | Synced | Runs when | Does |
|---|---|---|---|
| `launchpad.yml` | yes | `launchpad/**`, `config/**` changes; by hand. Only once `GH_APP_CLIENT_ID` is set | Plans the launchpad root, and applies it on `main` |
| `platform.yml` | yes | `platform/**`, `config/**`, `.terraform-version` changes; by hand | The same for platform (settings from `platform/tfvars/prod/`), once `LAUNCHPAD_READY` is set |
| `vending.yml` | yes | `vending/**`, `config/**`, `landingzones/**`, `templates/landingzone/**`, `.terraform-version` changes; by hand | The same for vending, once `LAUNCHPAD_READY` is set |
| `_tf-plan.yml` | yes | called | Format, init, validate, and plan with `-detailed-exitcode`. Comments the plan on the pull request and writes it to the run page. On `main`, when an apply is wanted, keeps the plan as a GPG-encrypted artifact |
| `_tf-apply.yml` | yes | called | Waits for approval (below), then applies exactly that plan file, on `main`, in the apply environment. With `seed_states`, then writes an empty state for each listed state that is missing (launchpad: platform's and vending's) |
| `sync.yml` | yes | weekdays; by hand | Offers the newest Fortytwo release as a pull request (below) |
| `fortytwo-files.yml` | yes | every pull request and push to `main` | Fails if a file a release put here was changed |
| `release.yml` | no, Fortytwo only | push to `main` in Fortytwo's repo | release-please, then packs and attests the release archive |

**A manual run** (`workflow_dispatch`) chooses `plan` or `apply` and a Terraform log level, as in the examples.

**Apply runs only** on `main`, when the plan has changes (exit code 2), and on a push or a manual `apply`. A run from
any other branch only plans. A push only plans where `apply_on_push` is false: `github.apply_on_push` in
`customer.yaml` for launchpad, platform and vending, or `github.apply_on_push` in a landing zone's file. Launchpad and
vending set it as `APPLY_ON_PUSH` on the plan environment.

### Applying

- **`apply_on_push` true** (the default): a push to `main` plans and applies. On GitHub Enterprise the apply
  environment's reviewers approve first.
- **`apply_on_push` false:** a push to `main` only plans. To apply, run the workflow by hand ("Run workflow", on
  `main`) with `apply`: it plans again and applies that plan, after the reviewers' approval where there are any.
- **GitHub Team:** a private repo's environment can't have reviewers, so an apply runs as soon as it starts. For a
  person to start each apply there, set `apply_on_push` to false.

## In each landing zone repo (written by vending)

| Workflow | Runs when | Does |
|---|---|---|
| `<env>.yml` | `terraform/tfvars/<env>/**` changes; by hand; called by `all-environments.yml` | Plans and applies that environment with the platform repo's `_tf-plan.yml` and `_tf-apply.yml` at `main` |
| `all-environments.yml` | `terraform/**` outside `tfvars/` changes; by hand | Calls each `<env>.yml` in promotion order. Each environment waits for the one before it to succeed |

When a pull request or push changes both the shared code and an environment's folder, both workflows start. The
environment's own workflow sees that the shared code changed, and leaves the environment to `all-environments.yml`.
So no environment runs twice.

## GitHub environments

Every root and every landing zone environment has two: `<name>-plan` (any branch) and `<name>-apply` (`main` only,
with reviewers). `<name>` is `launchpad`, `platform`, `vending`, or `<workload>-<env>`. Each identity's federated
credential trusts only its own environment.

| Name | Kind | On | Set by |
|---|---|---|---|
| `AZURE_TENANT_ID` | variable | both | launchpad (by hand for launchpad's own), vending |
| `AZURE_SUBSCRIPTION_ID` | variable | both | the same |
| `AZURE_CLIENT_ID` | variable | both: the plan identity on `-plan`, the apply identity on `-apply` | the same |
| `TFSTATE_RESOURCE_GROUP`, `TFSTATE_STORAGE_ACCOUNT`, `TFSTATE_CONTAINER`, `TFSTATE_KEY` | variables | both | the same |
| `TFSTATE_SUBSCRIPTION_ID` | variable, optional | both | when the state account is in another subscription than `AZURE_SUBSCRIPTION_ID` |
| `TFPLAN_PASSPHRASE` | secret | both, the same value | the same |
| `LANDINGZONE` | variable | both, landing zone environments only | vending: the landing zone's facts as JSON, passed to Terraform as `var.landingzone` |
| `APPLY_ON_PUSH` | variable | `-plan` | launchpad, vending: `false` when a push to `main` only plans (`apply_on_push`) |

Every caller of `_tf-plan.yml` and `_tf-apply.yml` passes `secrets: inherit`. A reusable workflow sees its environment's
secrets, such as `TFPLAN_PASSPHRASE`, only when the caller passes secrets on, at every step of the chain: a landing
zone's `all-environments.yml` passes them to each `<env>.yml` too.

**Repository level, platform repo only:**
- `LAUNCHPAD_READY`: set by launchpad once it has set up platform and vending. Until then their workflows skip.
- `RUNS_ON`: the runner labels, as JSON, from `github.runner_labels` in `customer.yaml`, set by launchpad. Every
  workflow runs on a runner that has all of them; while it isn't set, on GitHub's hosted runners (`ubuntu-latest`).
  It is a repository variable because `runs-on` can't read an environment's variables. Vending sets it on each
  landing zone repo too. If the organization doesn't allow GitHub's hosted runners, set it by hand before
  launchpad's first run.
- `GH_APP_CLIENT_ID` (variable) and `GH_APP_PRIVATE_KEY` (secret): the deploy App, for launchpad and vending.
- `FORTYTWO_SYNC_APP_CLIENT_ID` and `FORTYTWO_SYNC_APP_PRIVATE_KEY`: the customer's sync App.
- `FORTYTWO_SYNC_DELAY_DAYS` and `FORTYTWO_SOURCE_REPOSITORY`: optional.
- `FORTYTWO_SYNC_TEMPLATES`: `false` when the customer keeps its own landing zone template, from
  `fortytwo.sync_templates` in `customer.yaml`, set by launchpad. Default true.

## Self-hosted runners

`github.runner_labels` in `customer.yaml` moves every workflow, here and in the landing zone repos, onto the runners
with those labels: `RUNS_ON`, above. The runners are the customer's; Fortytwo's code doesn't make them. They need:
- **Linux (x64 or arm64)** with bash, git, curl, jq, gpg, unzip and the Azure CLI. GitHub's hosted images have them all.
  Terraform comes with each run (`hashicorp/setup-terraform`).
- **Access to the repos:** an organization runner group that allows this repo and the landing zone repos, which vending
  makes later: a group for all private repositories, or one that adds each new repo.
- **Outbound HTTPS** to GitHub (`github.com`, `api.github.com`, `codeload.github.com`, `*.githubusercontent.com`,
  `*.actions.githubusercontent.com`, and `*.blob.core.windows.net` for the plans, which are artifacts), to Terraform
  (`releases.hashicorp.com`, `registry.terraform.io`) and to Azure (`login.microsoftonline.com`, `management.azure.com`,
  `graph.microsoft.com`). From a spoke, that is through the hub's firewall: `internet_access` covers it, or rules of
  its own.
- **With private state accounts** ([configuration.md](configuration.md#private-state-accounts)): port 443 to the
  private endpoints' subnet, and DNS through the hub, so that `<account>.blob.core.windows.net` resolves to its private
  address. Platform's Private Link zones fall back to the internet for names they don't hold, so GitHub's artifact
  storage still resolves.

## Configuration files

Workflows and checks read their configuration from `.github/config/` (its README lists the files). It is synced with
the workflows, except release-please's, which only Fortytwo's repo uses.

## Releases

`release.yml` cuts releases with release-please from conventional commits (`.github/config/release-please.json`).
- **0.x until the product is ready for customers.** The first release is 0.1.0. While on 0.x, a `feat` or a breaking
  change bumps the minor version, and a `fix` the patch.
- **1.0.0 marks the first customer deployment.** Cut it on purpose, with a `Release-As: 1.0.0` footer in a commit
  message.
- **A release is published only with its archive.** release-please creates it as a draft. `release.yml` attaches the
  attested archive and `release-vX.Y.Z.json`, then publishes it. Fortytwo's repo has immutable releases on, so a
  published release's tag and files can't change. A customer's sync skips drafts.

## Sync

The customer's repo pulls from Fortytwo's repo; Fortytwo has no access to customer repos. Fortytwo's repo is public,
so reading its releases needs no access from Fortytwo. The sync uses one GitHub App, the customer's own:

| App | Owned by | Installed on | Permissions | Used for |
|---|---|---|---|---|
| Sync App | the customer | the customer's repo only | Contents, Pull requests and Workflows (write) | reading and verifying Fortytwo's public releases; the branch `fortytwo/sync` and its pull request |

- **Internal repos of Fortytwo's** use the same App setup as a customer, so they test the customer's path.

1. **Find the release.** `sync.yml` finds the newest release that is older than `FORTYTWO_SYNC_DELAY_DAYS`, or the
   one asked for by hand. It only moves forward.
2. **Verify the archive.** It downloads the release archive and checks with `gh attestation verify` that Fortytwo's
   `release.yml` built it, in a run from `main`. It also checks that the archive holds only workflows,
   `.github/config/`, `launchpad/`, `vending/`, `templates/`, Fortytwo's four docs (`docs/configuration.md`, `design.md`,
   `launchpad-setup.md`, `workflows.md`) and `.fortytwo/release.json`. Other files in `docs/` are the customer's own.
   The list of what may be replaced is in the sync workflow the customer repo already runs. So a release never adds a
   new synced folder in the same release that first allows it: the path goes into `sync.yml` one release before the
   folder ships. (v0.8.0 added `templates/` in one go; internal-dev's sync had to run once from a branch with the new
   workflow.)
3. **Replace the files.** It removes the files the current release listed, and unpacks the new ones. Files a release
   no longer has go away; nothing else is touched. With `FORTYTWO_SYNC_TEMPLATES` false, `templates/` is left as it
   is and out of `.fortytwo/release.json`, so the integrity check doesn't check it either.
4. **Open one pull request** on the branch `fortytwo/sync`, with the release notes in between. Its runs plan the
   change, and each apply waits for approval after the merge.

`platform/` is not synced: Dependabot bumps its modules in the customer repo (`.github/dependabot.yml`). `vending/`
is, except `naming.tf`: its modules and providers come with Fortytwo's releases.

## Not yet

- **Call home:** the last step of `_tf-plan.yml` and `_tf-apply.yml` is a disabled placeholder (`design.md`,
  "Call home").
- **To test on a real org:**
  - Dependabot pull requests: does the plan get its OIDC token and its environment's variables?
  - Can a landing zone repo call the platform repo's workflows at `main` once access is allowed?
