# Fortytwo Azure Landing Zone Template

This repository is a starting point for configuring and deploying Fortytwo's Azure Landing Zones offering for a customer. It is intentionally kept generic: it holds the Terraform configuration and customer- or environment-specific inputs needed to call Fortytwo's opinionated modules. Those modules, in turn, compose Azure Verified Modules (AVMs).

## Getting started

1. Copy this template into the customer's environment repository.
2. Set the customer and environment-specific values required by the Terraform configuration, such as the Microsoft Entra tenant ID, customer name, and customer short name. Keep the configuration aligned with the target Azure environment.
3. Configure the Azure identity and permissions required by the deployment workflows. Store credentials and other secrets in the repository or organization secret store; do not commit them to this repository.
4. Review the Terraform changes and workflow configuration for the target customer before deploying.

The required input names and values are defined by the Terraform configuration and the Fortytwo modules it uses. Update this README as the customer configuration and module usage are filled in.

## Deployment workflows

The Terraform deployment workflow coordinates deployment by calling reusable template workflows for the Terraform plan and Terraform apply steps. The plan workflow prepares and reports the proposed changes; the apply workflow applies the approved plan according to the repository's workflow configuration.

Review workflow triggers, inputs, permissions, and any approval requirements before running a deployment. Use the plan output to verify the intended changes before applying them.

## Repository automation

Repository workflows and automation also support dependency updates and code security, code scanning, and vulnerability scanning. These checks help keep both the Terraform configuration and the workflow dependencies maintained; review their findings and address applicable issues.

## Terraform state and local files

The `.gitignore` excludes Terraform state, local Terraform data and plan files. Keep state in the configured remote backend.

`.tfvars` files are checked in: in landing zone repos, `terraform/tfvars/<env>/` holds each environment's settings. They must never hold secrets: put those in GitHub environment secrets or Key Vault.

## Repository layout

```
.github/workflows/        pipelines: launchpad, platform, vending, sync; reusable _tf-plan and _tf-apply
.github/config/           configuration for the workflows, checks and tools (release-please, linters)
config/customer.yaml      the customer: tenant, subscriptions, regions, naming, GitHub organization
landingzones/<workload>/  one folder per workload (one repo), one <workload>-<env>.yaml per environment
launchpad/                Terraform root: sets up this repo, and the identities, state and GitHub environments for platform and vending
platform/                 Terraform root: management groups and policies, management, connectivity, identity
vending/                  Terraform root: everything that belongs to a landing zone
templates/landingzone/    what vending writes into each landing zone repo
docs/                     design, setup, workflows and configuration (from Fortytwo's releases); the customer's own docs beside them
```

## What Fortytwo keeps up to date

- **`.github/workflows/`, `.github/config/`, `launchpad/`, `templates/`** (the landing zone template, unless
  `fortytwo.sync_templates` is false) **and the four docs in `docs/`** (`configuration.md`, `design.md`,
  `launchpad-setup.md`, `workflows.md`) come from Fortytwo's releases. The customer repo's own `sync.yml` pulls
  each new release and offers it as a pull request. Fortytwo has no access to customer repos. Don't edit these
  files: the "Fortytwo synced files integrity check" workflow fails when they differ from the release.
- **Fortytwo's Terraform modules**, which `platform/` and `vending/` call, are bumped by Dependabot.
- **Everything else** is the customer's own after the first copy: `config/`, `landingzones/`, `platform/`,
  `vending/`, `templates/` when its sync is off, and any other file in `docs/`. Customer-specific resources go in
  `.tf` files of the customer's own, beside the module calls in `platform/` and `vending/`.

## Documentation

- [docs/design.md](docs/design.md): the design and the decisions behind it
- [docs/launchpad-setup.md](docs/launchpad-setup.md): setting up a customer, and the launchpad permissions
- [docs/workflows.md](docs/workflows.md): the pipelines, GitHub environments, variables and secrets
- [docs/configuration.md](docs/configuration.md): `config/customer.yaml` and the landing zone files
