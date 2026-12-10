# Templates

What vending writes into the repos it creates. Vending's Terraform reads these files (`file()`) and replaces the
tokens below.

**Synced from Fortytwo**, like the workflows and `launchpad/`: don't edit it in place. A customer who wants its own
landing zone template sets `fortytwo.sync_templates: false` in `config/customer.yaml`. The sync then leaves this
folder alone, and it is the customer's to change.

## `landingzone/`: each landing zone repo

| File | Written | Tokens |
|---|---|---|
| `.github/workflows/environment.yml` | for each environment, as `.github/workflows/<env>.yml`; written again when it changes here | `__WORKLOAD__`, `__ENVIRONMENT__`, `__PLATFORM_REPOSITORY__` |
| `.github/workflows/all-environments.yml` | once per repo; written again when it changes here | `__WORKLOAD__`, `__ORDER__` (for example `dev, test, prod`), `__JOBS__` |
| `.github/workflows/all-environments-job.yml` | one job per environment, in promotion order, joined into `__JOBS__` | `__ENVIRONMENT__`, `__NEEDS__` (empty for the first, else `    needs: <previous>` and a newline) |
| `terraform/*.tf`, `README.md`, `.gitignore` | once, when the repo is created; the team's afterwards | none |
| `terraform/tfvars/_environment/README.md` | once per environment, as `terraform/tfvars/<env>/README.md` | none |

Vending writes nothing else into the repo after it is made. What it made for each environment reaches the repo as
GitHub environment variables. `LANDINGZONE` (JSON, `var.landingzone`) holds names: the name suffixes, the network's
resource group, virtual network, subnets, NSGs and route tables, and the groups and tags. `network.tf` looks the
network up by those names.

`__PLATFORM_REPOSITORY__` is this repo (`<org>/<repo>`). The landing zone repos call its `_tf-plan.yml` and
`_tf-apply.yml` at `main`. Its Actions settings must allow access from repositories in the organization.
