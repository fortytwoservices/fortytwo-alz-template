# Names: <abbreviation>-<purpose>-<suffix>, written out in each resource, as in the platform. For example
# rg-app-app1-dev, or rg-app-app1-dev-swc when names carry the region. A name that allows no hyphens drops them where
# it is set: replace("st-app-${local.name_suffix[local.region]}", "-", "").
#
# The suffixes come from vending (var.landingzone.naming), so every landing zone follows the platform's convention.
locals {
  region = var.landingzone.region

  # The two suffixes: without the region (app1-dev), and with it, for each region (app1-dev-swc).
  suffix        = var.landingzone.naming.suffix
  suffix_region = var.landingzone.naming.suffix_region

  # The suffix names use, for each region: with the region only when the customer's names carry it.
  name_suffix = {
    for region, suffix in local.suffix_region : region => var.landingzone.naming.region_in_names ? suffix : local.suffix
  }
}
