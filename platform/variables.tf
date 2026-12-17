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
    address_space    = string
    routing_supernet = optional(list(string), [])
    firewall = optional(object({
      sku_tier                 = optional(string, "Standard")
      threat_intelligence_mode = optional(string, "Alert")
    }))
    dns_resolver = optional(bool, false)
  }))
  description = <<-EOT
    The hub networks, by region. One must be in customer.yaml's primary_region.
    - `address_space`: the hub's range, a /22. Its subnets are laid out in connectivity.tf.
    - `routing_supernet`: the region's summary ranges (its hub, platform networks and landing zones), which other
      regions' hubs send to this hub's firewall. Defaults to none.
    - `firewall`: an Azure Firewall. Defaults to none. `sku_tier` is Basic, Standard (default) or Premium; Basic has no
      DNS proxy. `threat_intelligence_mode` is Alert (default), Deny or Off; Basic is alert only.
    - `dns_resolver`: a DNS private resolver, which resolves the Private Link zones and the customer's own zones for
      the spokes and for on-premises. Defaults to false.
  EOT
  nullable    = false

  validation {
    condition     = alltrue([for hub in var.hubs : can(cidrhost(hub.address_space, 0)) && endswith(hub.address_space, "/22")])
    error_message = "Each hub's address_space must be a /22, for example 10.42.0.0/22."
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
      from        = list(string)
      protocols   = list(string)
      fqdns       = optional(list(string), [])
      fqdn_tags   = optional(list(string), [])
    })), {})
    network = optional(map(object({
      description = optional(string)
      from        = list(string)
      to          = list(string)
      ports       = list(string)
      protocols   = list(string)
    })), {})
  })
  default     = {}
  description = <<-EOT
    The platform's firewall rules, allowed in every hub with a firewall, by rule name. Each landing zone's own rules,
    and its internet access, come from vending.
    - `application`: HTTP, HTTPS and SQL by name. `from` source ranges; `protocols` as "Https:443"; `fqdns` (wildcards
      allowed) and/or `fqdn_tags` (Microsoft's lists, for example WindowsUpdate).
    - `network`: by address and port. `from` source ranges; `to` addresses, ranges or service tags (for example
      AzureMonitor); `ports`; `protocols` TCP, UDP, ICMP or Any. A Basic firewall takes no FQDNs here.
  EOT
  nullable    = false
}
