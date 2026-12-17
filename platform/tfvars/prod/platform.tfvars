# Platform in prod.
environment = "prod"

allowed_regions = [
  "norwayeast",
  "norwaywest",
  "swedencentral",
  "westeurope",
  "northeurope",
]

security_contact = "security@fortytwo.example" # who Defender for Cloud alerts

management_log_analytics_workspace = {
  retention_in_days = 30
}

# One hub, in the primary region. Its addresses come from config/customer.yaml's network: the hub takes the first /22
# of the region's range, and the rest is for its landing zones.
hubs = {
  swedencentral = {
    firewall = {
      sku_tier = "Basic"
    }
    # A Basic firewall has no DNS proxy, so the spokes resolve the Private Link zones through the resolver.
    dns_resolver = true
    # Azure Bastion, for RDP and SSH to machines without public addresses (variables.tf, hubs).
    # bastion = {
    #   sku              = "Standard"
    #   reader_group_ids = []   # Entra ID groups that may connect through it
    # }
  }
}

# The customer's own private DNS zones. The Private Link zones are chosen in dns.tf.
private_dns = {
  zones = []
}

# Allowed for every landing zone, whether or not it has internet access. Without from, a rule's source is its hub's
# region's range (config/customer.yaml's network).
firewall_rules = {
  application = {
    windows-update = {
      description = "Windows Update, Microsoft's list of its addresses."
      protocols   = ["Https:443", "Http:80"]
      fqdn_tags   = ["WindowsUpdate"]
    }
  }
  network = {
    azure-monitor = {
      description = "The Azure Monitor Agent, which the ALZ policies install on machines, sends to the central workspace."
      to          = ["AzureMonitor"]
      ports       = ["443"]
      protocols   = ["TCP"]
    }
    windows-activation = {
      description = "Windows activation against Azure's KMS (azkms.core.windows.net): Microsoft's two addresses."
      to          = ["20.118.99.224", "40.83.235.53"]
      ports       = ["1688"]
      protocols   = ["TCP"]
    }
  }
}
