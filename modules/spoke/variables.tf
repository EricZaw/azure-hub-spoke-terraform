variable "name" {
  description = "Spoke name, used in resource names (e.g. hubspoke-prod)."
  type        = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "address_space" {
  type = string
}

variable "subnets" {
  description = "Tier subnets with their allowed inbound rules. Anything not listed is denied."
  type = map(object({
    prefix = string
    inbound_rules = list(object({
      name     = string
      priority = number
      protocol = string
      ports    = list(string)
      source   = string
    }))
  }))
}

variable "firewall_private_ip" {
  description = "Hub firewall private IP, used as the next hop for 0.0.0.0/0."
  type        = string
}

variable "hub_vnet_id" {
  type = string
}

variable "hub_vnet_name" {
  type = string
}

variable "hub_resource_group" {
  type = string
}

variable "hub_mgmt_prefix" {
  description = "Hub management subnet. Routed via the firewall so return traffic stays symmetric."
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
