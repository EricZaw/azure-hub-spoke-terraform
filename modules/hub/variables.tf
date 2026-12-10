variable "prefix" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "address_space" {
  description = "Hub VNet address space (a /16 is expected)."
  type        = string
}

variable "mgmt_subnet_prefix" {
  description = "Management / jump-host subnet inside the hub."
  type        = string
}

variable "firewall_sku" {
  type = string
}

variable "firewall_policy_id" {
  type = string
}

variable "log_analytics_workspace_id" {
  type = string
}

variable "spoke_prefixes" {
  description = "Spoke address spaces; the management subnet reaches them only through the firewall."
  type        = list(string)
}

variable "tags" {
  type    = map(string)
  default = {}
}
