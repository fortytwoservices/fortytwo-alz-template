# This environment's values

Every `*.tfvars` and `*.tfvars.json` file in this folder is passed to Terraform for this environment, in name order.
When two files set the same variable, the later one wins.

- Put this environment's values in files of your own, for example `app.tfvars`: values for variables you declare in
  `terraform/variables.tf`.
- What vending made for this environment (its network, name suffixes and so on) is not here: it is `var.landingzone`,
  from the GitHub environment variable `LANDINGZONE`.

A change here runs this environment's workflow only.
