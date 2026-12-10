# Tiny Ubuntu VM with no public IP, used only to test segmentation.
# Connect with Azure Run Command or from the hub management subnet.

variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "admin_ssh_public_key" {
  type = string
}

variable "tags" {
  type    = map(string)
  default = {}
}

resource "azurerm_network_interface" "this" {
  name                = "nic-${var.name}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  ip_configuration {
    name                          = "ipconfig"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_linux_virtual_machine" "this" {
  #checkov:skip=CKV_AZURE_178:SSH key only (disable_password_authentication = true); checkov cannot see the key value.
  #checkov:skip=CKV_AZURE_50:VM agent extensions are needed for Run Command, which is how the segmentation tests are executed.
  name                            = var.name
  location                        = var.location
  resource_group_name             = var.resource_group_name
  size                            = "Standard_B1s"
  admin_username                  = "azureuser"
  disable_password_authentication = true
  allow_extension_operations      = true
  network_interface_ids           = [azurerm_network_interface.this.id]
  tags                            = var.tags

  admin_ssh_key {
    username   = "azureuser"
    public_key = var.admin_ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  lifecycle {
    precondition {
      condition     = length(trimspace(var.admin_ssh_public_key)) > 0
      error_message = "Set admin_ssh_public_key in terraform.tfvars when deploy_test_vms = true."
    }
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }
}

output "private_ip" {
  value = azurerm_network_interface.this.private_ip_address
}
