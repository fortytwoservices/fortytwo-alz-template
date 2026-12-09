# Landing zone repo

This workload's Terraform, for every one of its environments. Vending made this repo from the workload's folder in
the platform repo (`landingzones/<workload>/`), and made one landing zone for each environment file in that folder.

## Layout

```
terraform/
  *.tf              the workload's resources, the same code for every environment
  tfvars/
    <env>/
      *.tfvars      this environment's own values: every file here is loaded, in name order
```

**What vending made** for each environment reaches Terraform as `var.landingzone` (`terraform/variables.tf`):
- the subscription;
- the IDs and names of the network's resource group, virtual network, subnets, NSGs and route table;
- the address space and DNS servers;
- the Entra groups and the tags.

Vending keeps it in the GitHub environment variable `LANDINGZONE`, on both of the environment's GitHub
environments, and writes it again when anything in it changes. It is never a file in this repo.

## Pipelines

- **`.github/workflows/<env>.yml`** runs when `terraform/tfvars/<env>/` changes. It plans, and on `main` applies, that
  environment only.
- **`.github/workflows/all-environments.yml`** runs when the shared code changes (`terraform/` outside `tfvars/`). It
  runs every environment in order, and each must succeed before the next starts.
- **Plan and apply environments.** Each environment plans in the GitHub environment `<workload>-<env>-plan`, as its
  plan identity (Reader). It applies in `<workload>-<env>-apply`, as its apply identity, on `main` only and once the
  environment's reviewers approve. The apply makes exactly the changes the plan showed.
- **These workflow files belong to vending**, which writes them again. The plan and apply steps themselves come from
  the platform repo (`_tf-plan.yml`, `_tf-apply.yml`).

## Signing in and state

Nothing is secret, and nothing needs to be typed. Each GitHub environment holds its subscription, identity, state
account and `LANDINGZONE` as variables, which vending sets.
