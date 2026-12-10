# Configuration (draft)

The customer's settings, read by Terraform with `yamldecode`. Each root checks them with `validation` and `check`
blocks. The schema is a draft and will settle as the roots are built.

## `config/customer.yaml`

Read by launchpad, platform and vending. A key added in a later release must be optional, with a default.

| Key | Required | Meaning |
|---|---|---|
| `name` | yes | The customer's name. Also the top management group's, unless `top_management_group` gives another |
| `prefix` | yes | 2 to 8 lower-case letters and digits: the customer's code in every name. Quote it if it is all digits (`"42"`), or YAML reads a number |
| `tenant_id` | yes | The Entra tenant |
| `primary_region` | yes | Where launchpad's and the platform's shared resources go |
| `top_management_group` | no | The top management group's display name. Default: `name`. Its ID is the same, with hyphens for spaces (`Fortytwo test` → `Fortytwo-test`). `prepare.sh` makes it and writes it here, so a later change of `name` doesn't move it. Everything is built below it |
| `subscriptions` | yes | `management` and `connectivity`: subscription IDs. `identity` is optional while identity isn't deployed: leave it out, or give a placeholder (`00000000-0000-0000-0000-…`) |
| `github.organization`, `github.repository` | yes | This repo |
| `github.plan` | no | `enterprise` (default) or `team`. Team allows no reviewers on environments in private repos |
| `github.reviewers` | on Enterprise | `teams` (slugs) and `users` (logins) who approve each apply. They need access to the repo |
| `github.required_approvals` | no | Approvals a pull request to `main` needs. Default 1 |
| `github.admins_bypass` | no | Repository admins may merge without those approvals. Default false |
| `github.runner_labels` | no | The runner labels every workflow runs on: a job runs on a runner that has all of them, for example `[self-hosted, linux, azure]`. Default `[ubuntu-latest]`, GitHub's hosted runners. Launchpad sets it as `RUNS_ON` |
| `fortytwo.sync_templates` | no | false: the landing zone template (`templates/`) is the customer's own, and the Fortytwo sync leaves it alone. Default true. Launchpad sets it as `FORTYTWO_SYNC_TEMPLATES` |
| `launchpad` | no | `resource_group`, `storage_account` and `location` of what setup steps 4 and 5 made. Default `rg-<prefix>-launchpad`, `st<prefix>launchpadprod`, `primary_region` |

## `landingzones/<workload>/<workload>-<env>.yaml`

- **One folder per workload**, which vending turns into one repo, named after the folder.
- **One file per environment.** The environment's name is the file name without `<workload>-`. A file whose name
  doesn't start with its folder's name is refused.
- **Each file is one landing zone:**
  - its subscription, named by `subscription_id` (vending never creates one);
  - a spoke network;
  - plan and apply identities;
  - its own state;
  - its Entra groups, from `rbac_entra_groups` (below);
  - the GitHub environments `<workload>-<env>-plan` and `<workload>-<env>-apply` in the workload's repo.

**`subscription_id`**: the landing zone's subscription. The customer makes it under their own billing, and a person
moves it into `<top>-unused-subscriptions` before the file is merged. Vending then moves it into the management group
for the landing zone's `archetype`. Vending never creates or cancels a subscription: taking a landing zone away leaves
its subscription for a person to deal with.

**`owner`**: a user's UPN. It becomes the `Owner` tag, and the owner of the landing zone's Entra groups.

**`rbac_entra_groups`**: the landing zone's own Entra groups, made by vending when the landing zone is made.
- **Each key listed makes one group** named `grp-<prefix>-<workload>-<env>-<key>`. The group gets the built-in role of
  the same name on the landing zone's subscription. A key left out, or commented out, makes no group, and taking a key
  out deletes its group.
- **The keys:** `owner` (Owner), `contributor` (Contributor) and `reader` (Reader). Any other key is refused.
- **Under each key, its members:** users by UPN, or groups and service principals by object ID. An empty list makes
  the group with no members.
- **Owners of each group:** the landing zone's `owner`, and vending's apply identity, which created it and keeps it.

```yaml
owner: app1-lead@fortytwo.example
rbac_entra_groups:
  owner:
    - app1-lead@fortytwo.example
  reader:
    - app1-developer@fortytwo.example
```

See `landingzones/app1/` for an example. Still open: how address ranges are given, how names stay stable, where
firewall rules live, and the promotion order (`design.md`, open items).
