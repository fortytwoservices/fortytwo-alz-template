locals {
  # The customer: tenant, subscriptions, regions, naming, GitHub organization (docs/configuration.md).
  customer = yamldecode(file("${path.root}/../config/customer.yaml"))

  # One landing zone for each file landingzones/<workload>/<workload>-<env>.yaml, by "<workload>-<env>".
  # Checks and defaults come with the configuration schema (docs/configuration.md).
  landingzone_files = fileset("${path.root}/../landingzones", "*/*.yaml")
  landingzones = {
    for file in local.landingzone_files : trimsuffix(basename(file), ".yaml") => merge(
      yamldecode(file("${path.root}/../landingzones/${file}")),
      {
        workload    = dirname(file)
        environment = trimprefix(trimsuffix(basename(file), ".yaml"), "${dirname(file)}-")
      }
    )
  }
}
