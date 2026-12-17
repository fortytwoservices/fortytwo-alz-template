# Names: <abbreviation>-<purpose>-<suffix>, written out in each resource, as in platform/naming.tf, which must make the
# same names: vending finds platform's resources by name.
#   platform's:      suffix <prefix>-prod (42-prod), or with the region (42-prod-swc)
#   a landing zone's: suffix <workload>-<env> (app1-dev), or with the region (app1-dev-swc), passed to its repo
# A name that allows no hyphens drops them where it is set: replace("st-...", "-", "").
locals {
  # The short code of each region a name can carry.
  region_code = {
    northeurope   = "neu"
    norwayeast    = "noe"
    norwaywest    = "now"
    swedencentral = "swc"
    westeurope    = "weu"
  }

  # Platform's suffix for each region, to find its hubs.
  platform_suffix      = "${local.prefix}-prod"
  platform_name_suffix = { for region, code in local.region_code : region => local.region_in_names ? "${local.platform_suffix}-${code}" : local.platform_suffix }

  # Each landing zone's suffixes, and the one its names use, by "<workload>-<env>".
  landingzone_suffix        = { for key, lz in local.landingzone_files_read : key => key }
  landingzone_suffix_region = { for key, lz in local.landingzone_files_read : key => { for region, code in local.region_code : region => "${key}-${code}" } }
  landingzone_name_suffix = {
    for key, lz in local.landingzone_files_read : key => local.region_in_names ? local.landingzone_suffix_region[key][lz.region] : key
  }
}
