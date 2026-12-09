# Configuration (draft)

The customer's settings, read by Terraform with `yamldecode`. Each root checks them with `validation` and `check`
blocks. The schema is a draft and will settle as the roots are built.

## `config/customer.yaml`

Read by launchpad, platform and vending. A key added in a later release must be optional, with a default.

| Key | Required | Meaning |
|---|---|---|
| `name` | yes | The customer's name |
| `prefix` | yes | 2 to 8 lower-case letters and digits: the customer's code in every name |
| `tenant_id` | yes | The Entra tenant |
| `primary_region` | yes | Where launchpad's and the platform's shared resources go |
| `top_management_group` | yes | The group made by hand (setup, step 3). Everything is built below it |
| `subscriptions` | yes | `management`, `connectivity` and `identity`: subscription IDs |
| `github.organization`, `github.repository` | yes | This repo |
| `github.plan` | no | `enterprise` (default) or `team`. Team allows no reviewers on environments in private repos |
| `github.reviewers` | on Enterprise | `teams` (slugs) and `users` (logins) who approve each apply. They need access to the repo |
| `github.required_approvals` | no | Approvals a pull request to `main` needs. Default 1 |
| `github.admins_bypass` | no | Repository admins may merge without those approvals. Default false |
| `launchpad` | no | `resource_group`, `storage_account` and `location` of what setup steps 4 and 5 made. Default `rg-<prefix>-launchpad`, `st<prefix>launchpad`, `primary_region` |

## `landingzones/<workload>/<workload>-<env>.yaml`

- **One folder per workload**, which vending turns into one repo, named after the folder.
- **One file per environment.** The environment's name is the file name without `<workload>-`. A file whose name
  doesn't start with its folder's name is refused.
- **Each file is one landing zone:**
  - a subscription;
  - a spoke network;
  - plan and apply identities;
  - its own state;
  - Entra groups (reader, owner, and any extras under `access`);
  - the GitHub environments `<workload>-<env>-plan` and `<workload>-<env>-apply` in the workload's repo.

See `landingzones/app1/` for an example. Still open: how address ranges are given, how names stay stable, where
firewall rules live, and the promotion order (`design.md`, open items).
