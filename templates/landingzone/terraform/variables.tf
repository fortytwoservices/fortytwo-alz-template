# This environment's landing zone: what vending made for it. Vending keeps it in the GitHub environment variable
# LANDINGZONE (JSON) on <workload>-<env>-plan and -apply, and the pipeline passes it as TF_VAR_landingzone.
# Locally: export TF_VAR_landingzone="$(gh variable get LANDINGZONE -e <workload>-<env>-plan)".
variable "landingzone" {
  description = "This environment's landing zone, from the GitHub environment variable LANDINGZONE that vending sets."
  type = object({
    workload        = string # app1
    environment     = string # dev
    subscription_id = string
    region          = string # norwayeast

    # For the naming module: the customer's code, the workload's short name, the environment's and region's codes,
    # and the templates.
    naming = object({
      org         = string
      app         = string
      env         = string
      region_code = string
      templates   = map(string)
    })

    # The spoke, which vending owns. Put network interfaces and private endpoints in its subnets; change nothing else.
    network = object({
      resource_group_id    = string
      resource_group_name  = string
      virtual_network_id   = string
      virtual_network_name = string
      address_space        = list(string) # ["10.100.4.0/24"]
      dns_servers          = list(string) # the hub's, which resolve Private Link names
      route_table_id       = optional(string)
      subnets = map(object({ # by the name in the landing zone's file: workload, private_endpoints
        id                        = string
        name                      = string
        address_prefix            = string
        network_security_group_id = optional(string)
        route_table_id            = optional(string)
      }))
      hub = optional(object({
        virtual_network_id  = string
        firewall_private_ip = optional(string)
      }))
    })

    resource_groups = map(string)           # vending's groups by purpose (network, identity, state): resource ID
    groups          = optional(map(string)) # this landing zone's Entra groups by key (owner, contributor, reader): object ID
    tags            = map(string)           # the tags vending gives what it makes; give your resources the same
  })
}
