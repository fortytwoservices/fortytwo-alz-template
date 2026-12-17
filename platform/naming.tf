# Names: <abbreviation>-<purpose>-<suffix>, written out in each resource, for example rg-management-42-prod.
# A name that allows no hyphens drops them where it is set: replace("st-diag-${local.name_suffix[...]}", "-", "").
# To change the convention for a customer, change the suffixes here. vending/naming.tf must make the same names,
# because vending finds platform's resources by name.
locals {
  # The short code of each region a name can carry.
  region_code = {
    northeurope   = "neu"
    norwayeast    = "noe"
    norwaywest    = "now"
    swedencentral = "swc"
    westeurope    = "weu"
  }

  # The two suffixes: without the region (42-prod), and with it, for each region (42-prod-swc).
  suffix        = "${local.prefix}-${var.environment}"
  suffix_region = { for region, code in local.region_code : region => "${local.suffix}-${code}" }

  # The suffix names use, for each region. A customer in more than one region uses the suffix with the region. That is
  # decided when the project starts (customer.yaml naming.region_in_names), because changing it renames everything.
  name_suffix = { for region, _ in local.region_code : region => local.region_in_names ? local.suffix_region[region] : local.suffix }
}
