# Three Ubuntu 24.04 VMs, configured on first boot by cloud-init:
#   nva - hub jumpbox + egress NVA (IP forwarding + iptables SNAT for the private subnet)
#   web - public tier: nginx serving a status page and proxying /api/ to the app tier
#   app - private tier: JSON API on :8080 + heartbeat blobs written with its managed identity

locals {
  workload_rg = azurerm_resource_group.this["workload"].name

  # VMs that get a Standard public IP
  public_vms = toset(["nva", "web"])

  vms = {
    nva = {
      role          = "jumpbox-nva"
      subnet_id     = azurerm_subnet.hub_public.id
      private_ip    = local.nva_private_ip
      ip_forwarding = true
      custom_data = templatefile("${path.module}/cloud-init/nva.yaml.tftpl", {
        private_subnet_cidr = var.app_subnet_cidr
      })
    }
    web = {
      role          = "web"
      subnet_id     = azurerm_subnet.web.id
      private_ip    = local.web_private_ip
      ip_forwarding = false
      custom_data = templatefile("${path.module}/cloud-init/web.yaml.tftpl", {
        app_private_ip = local.app_private_ip
      })
    }
    app = {
      role          = "app"
      subnet_id     = azurerm_subnet.app.id
      private_ip    = local.app_private_ip
      ip_forwarding = false
      custom_data = templatefile("${path.module}/cloud-init/app.yaml.tftpl", {
        storage_account = azurerm_storage_account.lab.name
        container       = azurerm_storage_container.heartbeats.name
      })
    }
  }
}

resource "azurerm_public_ip" "vm" {
  for_each = local.public_vms

  name                = "pip-${var.prefix}-${each.key}"
  location            = var.location
  resource_group_name = local.workload_rg
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

resource "azurerm_network_interface" "vm" {
  for_each = local.vms

  name                  = "nic-${var.prefix}-${each.key}"
  location              = var.location
  resource_group_name   = local.workload_rg
  ip_forwarding_enabled = each.value.ip_forwarding
  tags                  = local.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = each.value.subnet_id
    private_ip_address_allocation = "Static"
    private_ip_address            = each.value.private_ip
    public_ip_address_id          = contains(local.public_vms, each.key) ? azurerm_public_ip.vm[each.key].id : null
  }
}

resource "azurerm_linux_virtual_machine" "vm" {
  for_each = local.vms

  name                  = "vm-${var.prefix}-${each.key}"
  computer_name         = "${var.prefix}-${each.key}"
  location              = var.location
  resource_group_name   = local.workload_rg
  size                  = var.vm_size
  admin_username        = var.admin_username
  network_interface_ids = [azurerm_network_interface.vm[each.key].id]
  custom_data           = base64encode(each.value.custom_data)

  disable_password_authentication = true

  admin_ssh_key {
    username   = var.admin_username
    public_key = file(pathexpand(var.ssh_public_key_path))
  }

  os_disk {
    name                 = "osdisk-${var.prefix}-${each.key}"
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  # Used by the Azure Monitor Agent and (on the app VM) for keyless access to storage
  identity {
    type = "SystemAssigned"
  }

  # Managed boot diagnostics storage (serial console + screenshots)
  boot_diagnostics {}

  tags = merge(local.tags, { "role" = each.value.role })
}

# Cost control: deallocate every VM each evening
resource "azurerm_dev_test_global_vm_shutdown_schedule" "vm" {
  for_each = local.vms

  virtual_machine_id    = azurerm_linux_virtual_machine.vm[each.key].id
  location              = var.location
  enabled               = true
  daily_recurrence_time = var.auto_shutdown_time
  timezone              = var.auto_shutdown_timezone
  tags                  = local.tags

  notification_settings {
    enabled = false
  }
}
