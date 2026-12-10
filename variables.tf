variable "location" {
  description = "Azure region for all resources."
  type        = string
  default     = "southeastasia"
}

variable "prefix" {
  description = "Short name used in every resource name."
  type        = string
  default     = "hubspoke"

  validation {
    condition     = can(regex("^[a-z0-9]{3,12}$", var.prefix))
    error_message = "prefix must be 3-12 lowercase letters or digits."
  }
}

variable "hub_address_space" {
  description = "Address space of the hub VNet."
  type        = string
  default     = "10.0.0.0/16"
}

variable "spokes" {
  description = <<-EOT
    Spoke VNets. Each spoke has three tiers (web, app, db).
    Traffic between spokes is forced through the hub firewall;
    traffic between tiers inside a spoke is controlled by NSGs.
  EOT
  type = map(object({
    address_space = string
    web_prefix    = string
    app_prefix    = string
    db_prefix     = string
  }))
  default = {
    prod = {
      address_space = "10.1.0.0/16"
      web_prefix    = "10.1.1.0/24"
      app_prefix    = "10.1.2.0/24"
      db_prefix     = "10.1.3.0/24"
    }
    nonprod = {
      address_space = "10.2.0.0/16"
      web_prefix    = "10.2.1.0/24"
      app_prefix    = "10.2.2.0/24"
      db_prefix     = "10.2.3.0/24"
    }
  }
}

variable "firewall_sku" {
  description = "Azure Firewall tier: Basic (lab, lower cost) or Standard / Premium."
  type        = string
  default     = "Basic"

  validation {
    condition     = contains(["Basic", "Standard", "Premium"], var.firewall_sku)
    error_message = "firewall_sku must be Basic, Standard or Premium."
  }
}

variable "allowed_egress_fqdns" {
  description = "Internet FQDNs the spokes may reach over HTTPS (egress allow-list)."
  type        = list(string)
  default = [
    "*.ubuntu.com",
    "packages.microsoft.com",
    "*.windowsupdate.com",
    "github.com",
  ]
}

variable "log_retention_days" {
  description = "Log Analytics retention for firewall logs."
  type        = number
  default     = 30
}

variable "deploy_test_vms" {
  description = "Deploy one small Ubuntu VM per spoke tier to prove the segmentation rules."
  type        = bool
  default     = false
}

variable "admin_ssh_public_key" {
  description = "SSH public key for the test VMs (only needed when deploy_test_vms = true)."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    project    = "azure-hub-spoke"
    managed_by = "terraform"
  }
}
