output "firewall_private_ip" {
  description = "Next hop for all spoke traffic."
  value       = module.hub.firewall_private_ip
}

output "firewall_public_ip" {
  description = "Public IP used for internet egress (SNAT)."
  value       = module.hub.firewall_public_ip
}

output "hub_vnet_id" {
  value = module.hub.vnet_id
}

output "spoke_vnet_ids" {
  value = { for k, m in module.spoke : k => m.vnet_id }
}

output "spoke_subnet_ids" {
  value = { for k, m in module.spoke : k => m.subnet_ids }
}

output "test_vm_private_ips" {
  description = "Private IPs of the optional test VMs."
  value       = { for k, m in module.test_vm : k => m.private_ip }
}
