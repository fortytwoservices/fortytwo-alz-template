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
- the subscription and region;
- the name suffixes: `terraform/naming.tf` gives `local.name_suffix[region]`, for names like `rg-app-app1-dev`;
- the names of the network's resource group, virtual network, subnets, NSGs and route tables. `terraform/network.tf`
  looks them up in Azure and gives `local.network`: IDs, address ranges, DNS servers and routes;
- the Entra groups and the tags.

The network is vending's: use it (a private endpoint in `local.network.subnets["private_endpoints"].id`), but don't
manage it here.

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

`terraform/providers.tf` sets up `azapi`, `azurerm` and `azuread` for the environment's subscription. azurerm uses
Entra ID for storage data and registers no resource providers: vending did. The landing zone's identities have no
Microsoft Graph permissions, so `azuread` can read or change users, groups or apps only once an administrator grants
them one.
