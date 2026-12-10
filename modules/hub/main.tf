locals {
  # Fixed hub layout carved from the hub address space (/16 -> /26 and /24 blocks).
  firewall_subnet_prefix      = cidrsubnet(var.address_space, 10, 0) # 10.0.0.0/26
  firewall_mgmt_subnet_prefix = cidrsubnet(var.address_space, 10, 1) # 10.0.0.64/26 (Basic tier only)
  gateway_subnet_prefix       = cidrsubnet(var.address_space, 11, 8) # 10.0.1.0/27 reserved for ExpressRoute/VPN
  is_basic                    = var.firewall_sku == "Basic"
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${var.prefix}-hub"
  location            = var.location
  resource_group_name = var.resource_group_name
  address_space       = [var.address_space]
  tags                = var.tags
}

# Azure requires these exact subnet names.
resource "azurerm_subnet" "firewall" {
  name                 = "AzureFirewallSubnet"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [local.firewall_subnet_prefix]
}

resource "azurerm_subnet" "firewall_mgmt" {
  #checkov:skip=CKV2_AZURE_31:Azure does not support NSGs on AzureFirewallManagementSubnet.
  count = local.is_basic ? 1 : 0

  name                 = "AzureFirewallManagementSubnet"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [local.firewall_mgmt_subnet_prefix]
}

resource "azurerm_subnet" "gateway" {
  name                 = "GatewaySubnet"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [local.gateway_subnet_prefix]
}

# Management / jump-host subnet: the only source allowed to administer spokes.
resource "azurerm_subnet" "mgmt" {
  name                 = "snet-mgmt"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.mgmt_subnet_prefix]
}

resource "azurerm_network_security_group" "mgmt" {
  name                = "nsg-${var.prefix}-hub-mgmt"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  # No inbound from the internet. Admins arrive over VPN/ExpressRoute or Bastion.
  security_rule {
    name                       = "deny-all-inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "mgmt" {
  subnet_id                 = azurerm_subnet.mgmt.id
  network_security_group_id = azurerm_network_security_group.mgmt.id
}

# Management traffic to the spokes goes through the firewall (inspected and logged),
# not straight across the peering.
resource "azurerm_route_table" "mgmt" {
  name                          = "rt-${var.prefix}-hub-mgmt"
  location                      = var.location
  resource_group_name           = var.resource_group_name
  bgp_route_propagation_enabled = false
  tags                          = var.tags

  dynamic "route" {
    for_each = toset(var.spoke_prefixes)
    content {
      name                   = "to-${replace(replace(route.value, ".", "-"), "/", "_")}-via-firewall"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = azurerm_firewall.this.ip_configuration[0].private_ip_address
    }
  }
}

resource "azurerm_subnet_route_table_association" "mgmt" {
  subnet_id      = azurerm_subnet.mgmt.id
  route_table_id = azurerm_route_table.mgmt.id
}

resource "azurerm_public_ip" "firewall" {
  name                = "pip-${var.prefix}-afw"
  location            = var.location
  resource_group_name = var.resource_group_name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_public_ip" "firewall_mgmt" {
  count = local.is_basic ? 1 : 0

  name                = "pip-${var.prefix}-afw-mgmt"
  location            = var.location
  resource_group_name = var.resource_group_name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_firewall" "this" {
  #checkov:skip=CKV_AZURE_216:Threat intelligence mode is set on the firewall policy (Deny on Standard/Premium; Basic supports Alert only).
  name                = "afw-${var.prefix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  sku_name            = "AZFW_VNet"
  sku_tier            = var.firewall_sku
  firewall_policy_id  = var.firewall_policy_id
  tags                = var.tags

  ip_configuration {
    name                 = "ipconfig"
    subnet_id            = azurerm_subnet.firewall.id
    public_ip_address_id = azurerm_public_ip.firewall.id
  }

  # Basic tier needs a separate management IP configuration.
  dynamic "management_ip_configuration" {
    for_each = local.is_basic ? [1] : []
    content {
      name                 = "mgmt-ipconfig"
      subnet_id            = azurerm_subnet.firewall_mgmt[0].id
      public_ip_address_id = azurerm_public_ip.firewall_mgmt[0].id
    }
  }
}

# Send all firewall logs (allowed and denied flows, threat intel) to Log Analytics.
resource "azurerm_monitor_diagnostic_setting" "firewall" {
  name                           = "diag-afw-to-law"
  target_resource_id             = azurerm_firewall.this.id
  log_analytics_workspace_id     = var.log_analytics_workspace_id
  log_analytics_destination_type = "Dedicated"

  enabled_log {
    category_group = "allLogs"
  }
}
