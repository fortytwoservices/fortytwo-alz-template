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

The `.gitignore` excludes Terraform state, local Terraform data, and `.tfvars` files because they can contain sensitive or environment-specific values. Keep state in the configured remote backend, and provide local inputs securely rather than committing them.
