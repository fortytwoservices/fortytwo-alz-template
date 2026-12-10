# This environment's landing zone: what vending made for it. Vending keeps it in the GitHub environment variable
# LANDINGZONE (JSON) on <workload>-<env>-plan and -apply, and the pipeline passes it as TF_VAR_landingzone.
# Locally: export TF_VAR_landingzone="$(gh variable get LANDINGZONE -e <workload>-<env>-plan)".
#
# It holds names. network.tf looks up the network by those names, so its IDs and address ranges are always Azure's.
variable "landingzone" {
  description = "This environment's landing zone, from the GitHub environment variable LANDINGZONE that vending sets."
  type = object({
    workload        = string # app1
    environment     = string # dev
    subscription_id = string
    region          = string # swedencentral

    # The name suffixes (naming.tf), as the platform makes them.
    naming = object({
      suffix          = string      # app1-dev
      suffix_region   = map(string) # by region: { swedencentral = "app1-dev-swc", ... }
      region_in_names = bool        # names carry the region (customer.yaml naming.region_in_names)
    })

    # The spoke network, which vending manages (network.tf). Put network interfaces and private endpoints in its
    # subnets; change nothing else.
    network = object({
      resource_group_name  = string
      virtual_network_name = string
      subnets = map(object({ # by the subnet's key in the landing zone's file, for example app or private_endpoints
        name                        = string
        network_security_group_name = optional(string)
        route_table_name            = optional(string)
      }))
    })

    groups = optional(map(string), {}) # this landing zone's Entra groups by key (owner, contributor, reader): object ID
    tags   = map(string)               # the tags vending gives what it makes; give your resources the same
  })
}
