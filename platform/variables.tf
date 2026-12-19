# Platform's settings for one environment, from tfvars/<environment>/ (the pipeline loads every file there).

variable "environment" {
  type        = string
  description = "The environment: part of every name. Platform has only prod today."
  nullable    = false
}

variable "allowed_regions" {
  type        = list(string)
  description = "Regions resources and resource groups may be created in, in the landing zones and sandboxes (Deny-Resource-Locations, Deny-RSG-Locations)."
  nullable    = false
}

variable "security_contact" {
  type        = string
  description = "The mailbox Microsoft Defender for Cloud sends security alerts to (ALZ's Deploy-MDFC-Config)."
  nullable    = false

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.security_contact))
    error_message = "security_contact must be an email address."
  }
}

variable "management_log_analytics_workspace" {
  type = object({
    retention_in_days = optional(number, 30)
    daily_quota_gb    = optional(number)
  })
  default     = {}
  description = <<-EOT
    The central Log Analytics workspace in the management subscription (log-management-<suffix>):
    - `retention_in_days`: how long logs are kept. Defaults to 30.
    - `daily_quota_gb`: a daily ingestion cap in GB. Defaults to none.
  EOT
  nullable    = false
}

variable "hubs" {
  type = map(object({
    firewall = optional(object({
      sku_tier                 = optional(string, "Standard")
      threat_intelligence_mode = optional(string, "Alert")
    }))
    dns_resolver = optional(bool, false)
    bastion = optional(object({
      sku                    = optional(string, "Standard")
      zones                  = optional(list(string))
      scale_units            = optional(number, 2)
      copy_paste_enabled     = optional(bool, true)
      file_copy_enabled      = optional(bool, false)
      ip_connect_enabled     = optional(bool, false)
      kerberos_enabled       = optional(bool, false)
      shareable_link_enabled = optional(bool, false)
      tunneling_enabled      = optional(bool, false)
      reader_group_ids       = optional(list(string), [])
    }))
  }))
  description = <<-EOT
    The hub networks, by region. One must be in customer.yaml's primary_region. Their addresses come from
    customer.yaml's network (connectivity.tf): network.regions.<region>.connectivity, or else the first /22 of
    the region's range.
    - `firewall`: an Azure Firewall. Defaults to none. `sku_tier` is Basic, Standard (default) or Premium; Basic has no
      DNS proxy. `threat_intelligence_mode` is Alert (default), Deny or Off; Basic is alert only.
    - `dns_resolver`: a DNS private resolver, which resolves the Private Link zones and the customer's own zones for
      the spokes and for on-premises. Defaults to false.
    - `bastion`: Azure Bastion, for RDP and SSH to machines in the hub and its landing zones without public addresses
      on them. Defaults to none. It takes the hub's AzureBastionSubnet (connectivity.tf) and a public address of its
      own, and sends its logs to the central workspace. `sku` is Basic, Standard (default) or Premium; it changes in
      place upward only. `zones` (for example ["1", "2", "3"], where the region offers them) can't change once it
      exists. `scale_units`: its instances, 2 (default) to 50; more than 2 needs Standard or Premium. Features, each
      false by default: `kerberos_enabled` (Kerberos sign-in to domain-joined machines), and with Standard or Premium
      `file_copy_enabled`, `ip_connect_enabled` (connections by private address, not only to Azure VMs),
      `shareable_link_enabled` and `tunneling_enabled` (the native client: az network bastion ssh, rdp and tunnel).
      `copy_paste_enabled` is true by default; only Standard and Premium can turn it off. `reader_group_ids`: Entra ID
      groups, by object ID, that get Reader on the bastion host, which connecting needs besides Reader on the machine
      (and on its network interface). Defaults to none.
  EOT
  nullable    = false

  validation {
    condition = alltrue(flatten([for hub in var.hubs : [for group in try(hub.bastion.reader_group_ids, []) :
      can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", group))
    ]]))
    error_message = "hubs: bastion.reader_group_ids are Entra ID groups' object IDs."
  }
}

variable "private_dns" {
  type = object({
    zones = optional(list(string), [])
  })
  default     = {}
  description = <<-EOT
    Private DNS. The Private Link zones are chosen in dns.tf (local.private_link_zones).
    - `zones`: the customer's own private zones, for example azure.contoso.com, linked to the hubs. Defaults to none.
  EOT
  nullable    = false
}

variable "firewall_rules" {
  type = object({
    application = optional(map(object({
      description = optional(string)
      from        = optional(list(string))
      protocols   = list(string)
      fqdns       = optional(list(string), [])
      fqdn_tags   = optional(list(string), [])
    })), {})
    network = optional(map(object({
      description = optional(string)
      from        = optional(list(string))
      to          = list(string)
      ports       = list(string)
      protocols   = list(string)
    })), {})
  })
  default     = {}
  description = <<-EOT
    The platform's firewall rules, allowed in every hub with a firewall, by rule name. Each landing zone's own rules,
    and its internet access, come from vending.
    - `application`: HTTP, HTTPS and SQL by name. `from` source ranges, by default the hub's region's range
      (customer.yaml's network); `protocols` as "Https:443"; `fqdns` (wildcards allowed) and/or `fqdn_tags`
      (Microsoft's lists, for example WindowsUpdate).
    - `network`: by address and port. `from` source ranges, by default the hub's region's range; `to` addresses,
      ranges or service tags (for example AzureMonitor); `ports`; `protocols` TCP, UDP, ICMP or Any. A Basic firewall
      takes no FQDNs here.
  EOT
  nullable    = false
}

variable "platform_network_subnets" {
  type        = map(map(string))
  default     = {}
  description = <<-EOT
    The subnets of the platform's networks (networks.tf), by network: "<region>/connectivity" (the hub),
    "<region>/management" or "<region>/identity", then subnet name => address prefix, each inside the network's range
    from customer.yaml's network.regions. Each subnet gets its own NSG. For example:
      "swedencentral/identity"     = { domain_controllers = "10.42.5.0/27", servers = "10.42.5.32/27" }
      "swedencentral/connectivity" = { appliances = "10.42.2.0/26" }
    - management and identity: defaults to one subnet, the whole range.
    - connectivity: added to the hub's own subnets. Not in the places the hub's layout keeps (connectivity.tf), for
      the firewall, gateway, Bastion and resolver, turned on or not. Defaults to none. Landing zones reach them
      straight over their peering, past the firewall: private endpoints belong in management or identity.
    A subnet changed or taken away after it holds anything is replaced, with what is in it.
  EOT
  nullable    = false
}
