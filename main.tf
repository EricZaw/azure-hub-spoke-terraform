locals {
  # Admin (jump host) subnet in the hub: the only place allowed to manage spoke workloads.
  hub_mgmt_prefix = cidrsubnet(var.hub_address_space, 8, 3) # 10.0.3.0/24 by default

  # Tier-to-tier NSG rules, built per spoke. Anything not listed is denied.
  spoke_subnets = {
    for name, s in var.spokes : name => {
      web = {
        prefix = s.web_prefix
        inbound_rules = [
          { name = "allow-https-from-hub", priority = 100, protocol = "Tcp", ports = ["443"], source = var.hub_address_space },
          { name = "allow-ssh-from-mgmt", priority = 200, protocol = "Tcp", ports = ["22"], source = local.hub_mgmt_prefix },
        ]
      }
      app = {
        prefix = s.app_prefix
        inbound_rules = [
          { name = "allow-app-from-web", priority = 100, protocol = "Tcp", ports = ["8443"], source = s.web_prefix },
          { name = "allow-ssh-from-mgmt", priority = 200, protocol = "Tcp", ports = ["22"], source = local.hub_mgmt_prefix },
        ]
      }
      db = {
        prefix = s.db_prefix
        inbound_rules = [
          { name = "allow-sql-from-app", priority = 100, protocol = "Tcp", ports = ["1433", "5432"], source = s.app_prefix },
          { name = "allow-ssh-from-mgmt", priority = 200, protocol = "Tcp", ports = ["22"], source = local.hub_mgmt_prefix },
        ]
      }
    }
  }
}

resource "azurerm_resource_group" "hub" {
  name     = "rg-${var.prefix}-hub"
  location = var.location
  tags     = var.tags
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${var.prefix}-hub"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  sku                 = "PerGB2018"
  retention_in_days   = var.log_retention_days
  tags                = var.tags
}

module "hub" {
  source = "./modules/hub"

  prefix                     = var.prefix
  location                   = var.location
  resource_group_name        = azurerm_resource_group.hub.name
  address_space              = var.hub_address_space
  mgmt_subnet_prefix         = local.hub_mgmt_prefix
  firewall_sku               = var.firewall_sku
  firewall_policy_id         = azurerm_firewall_policy.this.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  spoke_prefixes             = [for s in var.spokes : s.address_space]
  tags                       = var.tags
}

resource "azurerm_resource_group" "spoke" {
  for_each = var.spokes

  name     = "rg-${var.prefix}-spoke-${each.key}"
  location = var.location
  tags     = merge(var.tags, { environment = each.key })
}

module "spoke" {
  source   = "./modules/spoke"
  for_each = var.spokes

  name                = "${var.prefix}-${each.key}"
  location            = var.location
  resource_group_name = azurerm_resource_group.spoke[each.key].name
  address_space       = each.value.address_space
  subnets             = local.spoke_subnets[each.key]
  firewall_private_ip = module.hub.firewall_private_ip
  hub_vnet_id         = module.hub.vnet_id
  hub_vnet_name       = module.hub.vnet_name
  hub_resource_group  = azurerm_resource_group.hub.name
  hub_mgmt_prefix     = local.hub_mgmt_prefix
  tags                = merge(var.tags, { environment = each.key })
}

# Optional: one tiny VM per tier, used only to prove the rules work.
module "test_vm" {
  source = "./modules/test-vm"
  for_each = var.deploy_test_vms ? {
    for pair in flatten([
      for spoke, tiers in local.spoke_subnets : [
        for tier, _ in tiers : { spoke = spoke, tier = tier }
      ]
    ]) : "${pair.spoke}-${pair.tier}" => pair
  } : {}

  name                 = "vm-${var.prefix}-${each.key}"
  location             = var.location
  resource_group_name  = azurerm_resource_group.spoke[each.value.spoke].name
  subnet_id            = module.spoke[each.value.spoke].subnet_ids[each.value.tier]
  admin_ssh_public_key = var.admin_ssh_public_key
  tags                 = var.tags
}
