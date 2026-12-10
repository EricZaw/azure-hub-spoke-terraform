# Central firewall policy. Azure Firewall denies everything by default;
# these collections open only what each zone needs.

locals {
  spoke_prefixes = { for name, s in var.spokes : name => s.address_space }
  all_spokes     = values(local.spoke_prefixes)
}

resource "azurerm_firewall_policy" "this" {
  #checkov:skip=CKV_AZURE_220:IDPS needs the Premium tier; this lab uses Basic by default.
  name                = "afwp-${var.prefix}"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  sku                 = var.firewall_sku

  # Basic tier supports threat intelligence in Alert mode only.
  threat_intelligence_mode = var.firewall_sku == "Basic" ? "Alert" : "Deny"

  tags = var.tags
}

resource "azurerm_firewall_policy_rule_collection_group" "segmentation" {
  name               = "rcg-segmentation"
  firewall_policy_id = azurerm_firewall_policy.this.id
  priority           = 100

  # Explicit deny first, so blocked attempts show clearly in the logs.
  network_rule_collection {
    name     = "deny-nonprod-to-prod"
    priority = 100
    action   = "Deny"

    rule {
      name                  = "nonprod-to-prod-any"
      protocols             = ["Any"]
      source_addresses      = [lookup(local.spoke_prefixes, "nonprod", "0.0.0.0/32")]
      destination_addresses = [lookup(local.spoke_prefixes, "prod", "0.0.0.0/32")]
      destination_ports     = ["*"]
    }
  }

  network_rule_collection {
    name     = "allow-management"
    priority = 200
    action   = "Allow"

    rule {
      name                  = "mgmt-to-spokes-ssh"
      protocols             = ["TCP"]
      source_addresses      = [local.hub_mgmt_prefix]
      destination_addresses = local.all_spokes
      destination_ports     = ["22"]
    }
  }

  network_rule_collection {
    name     = "allow-infra-services"
    priority = 300
    action   = "Allow"

    # Azure VM agent and extensions (e.g. Run Command) need regional Azure endpoints.
    rule {
      name                  = "spokes-to-azure-platform"
      protocols             = ["TCP"]
      source_addresses      = local.all_spokes
      destination_addresses = ["AzureCloud.${var.location}"]
      destination_ports     = ["443"]
    }

    rule {
      name                  = "spokes-to-ntp"
      protocols             = ["UDP"]
      source_addresses      = local.all_spokes
      destination_addresses = ["*"]
      destination_ports     = ["123"]
    }
  }
}

resource "azurerm_firewall_policy_rule_collection_group" "egress" {
  name               = "rcg-internet-egress"
  firewall_policy_id = azurerm_firewall_policy.this.id
  priority           = 200

  # Spokes reach the internet only through an FQDN allow-list.
  application_rule_collection {
    name     = "allow-approved-fqdns"
    priority = 100
    action   = "Allow"

    rule {
      name              = "spokes-https-allowlist"
      source_addresses  = local.all_spokes
      destination_fqdns = var.allowed_egress_fqdns

      protocols {
        type = "Https"
        port = 443
      }
    }
  }

  depends_on = [azurerm_firewall_policy_rule_collection_group.segmentation]
}
