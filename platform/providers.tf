# Azure: OIDC in the pipeline (the platform identities), the Azure CLI locally.
provider "azapi" {}

# The ALZ library: Microsoft's, through lib/'s dependency on platform/alz, with Fortytwo's additions in lib/.
provider "alz" {
  library_references = [
    { custom_url = "${path.root}/lib" },
  ]
}
