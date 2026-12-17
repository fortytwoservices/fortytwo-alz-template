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

# One hub, in the primary region. 10.42.0.0/22: the hub. The rest of 10.42.0.0/16 is for the platform networks and the
# landing zones in Sweden Central.
hubs = {
  swedencentral = {
    address_space    = "10.42.0.0/22"
    routing_supernet = ["10.42.0.0/16"]
    firewall = {
      sku_tier = "Basic"
    }
    # A Basic firewall has no DNS proxy, so the spokes resolve the Private Link zones through the resolver.
    dns_resolver = true
  }
}

# The customer's own private DNS zones. The Private Link zones are chosen in dns.tf.
private_dns = {
  zones = []
}

# Allowed for every landing zone in Sweden Central (10.42.0.0/16), whether or not it has internet access.
firewall_rules = {
  application = {
    windows-update = {
      description = "Windows Update, Microsoft's list of its addresses."
      from        = ["10.42.0.0/16"]
      protocols   = ["Https:443", "Http:80"]
      fqdn_tags   = ["WindowsUpdate"]
    }
  }
  network = {
    azure-monitor = {
      description = "The Azure Monitor Agent, which the ALZ policies install on machines, sends to the central workspace."
      from        = ["10.42.0.0/16"]
      to          = ["AzureMonitor"]
      ports       = ["443"]
      protocols   = ["TCP"]
    }
    windows-activation = {
      description = "Windows activation against Azure's KMS (azkms.core.windows.net): Microsoft's two addresses."
      from        = ["10.42.0.0/16"]
      to          = ["20.118.99.224", "40.83.235.53"]
      ports       = ["1688"]
      protocols   = ["TCP"]
    }
  }
}
