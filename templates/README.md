# Templates

What vending writes into the repos it creates. Vending's Terraform reads these files (`file()`) and replaces the
tokens below. Like the rest of `vending/`, this folder is a one-time copy: a customer may adapt the starting content
for its own landing zones.

## `landingzone/`: each landing zone repo

| File | Written | Tokens |
|---|---|---|
| `.github/workflows/environment.yml` | once per environment, as `.github/workflows/<env>.yml`, and kept as written | `__WORKLOAD__`, `__ENVIRONMENT__`, `__PLATFORM_REPOSITORY__` |
| `.github/workflows/all-environments.yml` | once per repo, kept as written | `__WORKLOAD__`, `__ORDER__` (for example `dev, test, prod`), `__JOBS__` |
| `.github/workflows/all-environments-job.yml` | one job per environment, in promotion order, joined into `__JOBS__` | `__ENVIRONMENT__`, `__NEEDS__` (empty for the first, else `    needs: <previous>` and a newline) |
| `terraform/*.tf`, `README.md`, `.gitignore` | once, when the repo is created; the team's afterwards | none |
| `terraform/tfvars/_environment/README.md` | once per environment, as `terraform/tfvars/<env>/README.md` | none |

Vending writes nothing else into the repo after it is made. What it made for each environment reaches the repo as
GitHub environment variables. `LANDINGZONE` (JSON, `var.landingzone`) holds the network's IDs, address space, subnets,
NSGs, route table, DNS servers, groups and tags.

`__PLATFORM_REPOSITORY__` is this repo (`<org>/<repo>`). The landing zone repos call its `_tf-plan.yml` and
`_tf-apply.yml` at `main`. Its Actions settings must allow access from repositories in the organization.
